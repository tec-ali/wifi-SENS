/*
 * Signalverarbeitung fuer WLAN-CSI:
 *  - Bewegung: Variationskoeffizient der (pro Paket normierten) Unterträger-
 *    Amplituden ueber ein 1-s-Fenster, relativ zum Grundrauschen.
 *  - Atmung / Herzschlag: Amplitudenverlauf von 16 Unterträgern, auf 10 Hz
 *    gemittelt, 25.6 s Fenster, Hann-Fenster + DFT in den Frequenzbaendern,
 *    normierte Leistungsspektren werden aufsummiert (phasenunabhaengig).
 *
 *  Herzfrequenz aus CSI-Amplituden ist experimentell und nur bei ruhig
 *  sitzender/liegender Person nahe am Sensor brauchbar.
 */
#include "dsp.h"
#include <math.h>
#include <stdlib.h>
#include <string.h>
#include "freertos/FreeRTOS.h"
#include "freertos/queue.h"
#include "freertos/task.h"
#include "esp_timer.h"
#include "esp_log.h"
#include "config.h"
#include "state.h"
#include "netmon.h"

#define TAG "dsp"

#define WIN_MAX     100          /* max. Pakete im Bewegungsfenster      */
#define VFS         10.0f        /* Abtastrate Vitalsignal [Hz]          */
#define VN          256          /* Fensterlaenge Vitalsignal (25.6 s)   */
#define VSC         16           /* Anzahl ausgewerteter Unterträger     */
#define K_LO        3            /* 0.12 Hz =  7 /min                    */
#define K_BR_HI     15           /* 0.59 Hz = 35 /min                    */
#define K_HR_LO     19           /* 0.74 Hz = 45 /min                    */
#define K_HR_HI     51           /* 1.99 Hz = 120 /min                   */

static const uint8_t VSC_IDX[VSC] = { 2, 5, 8, 11, 14, 17, 20, 23, 40, 43, 46, 49, 52, 55, 58, 61 };

static QueueHandle_t s_q;

/* Bewegungsfenster */
static uint8_t s_win[WIN_MAX][RUVIEW_MAX_SC];
static float   s_win_scale[WIN_MAX];
static int     s_win_pos, s_win_cnt, s_nsc;
static uint16_t s_len_lock;
static int     s_len_mismatch;

/* Vitalsignal */
static float   s_vbuf[VSC][VN];
static int     s_vpos, s_vcnt;
static float   s_bin_acc[VSC];
static int     s_bin_n;
static int64_t s_bin_start;
static float   s_cos[VN], s_sin[VN];
static float   s_x[VN], s_hann[VN];
static float   s_spec[K_HR_HI + 2];

/* Zustand */
static float   s_floor = -1;
static float   s_level_ema;
static bool    s_motion_now, s_motion_state;
static int64_t s_last_motion_us = -100000000LL;
static float   s_presence_hist;     /* gleitender Anteil "aktiv"          */
static uint32_t s_rate_cnt;
static int64_t s_rate_t0;

/* Kalibrierung */
static volatile bool s_calib_req;
static volatile uint16_t s_calib_secs;
static bool    s_calib_active;
static int64_t s_calib_t0, s_calib_len_us;
static double  s_calib_sum;
static int     s_calib_n;

float dsp_threshold(float range_m, uint8_t sensitivity)
{
    float eff = 0.6f * (range_m / 10.0f) + 0.4f * (sensitivity / 100.0f);
    if (eff < 0) eff = 0;
    if (eff > 1) eff = 1;
    return 6.0f - 4.8f * eff;   /* 6.0 (unempfindlich) .. 1.2 (sehr empfindlich) */
}

void dsp_push_sample(const csi_sample_t *s)
{
    if (s_q) xQueueSend(s_q, s, 0);
}

void dsp_start_calibration(uint16_t seconds)
{
    s_calib_secs = seconds < 3 ? 3 : seconds;
    s_calib_req = true;
}

void dsp_reset_calibration(void)
{
    ruview_config_t cfg;
    config_get(&cfg);
    cfg.baseline = 0;
    config_set(&cfg);
    s_floor = -1;
}

static void reset_windows(void)
{
    s_win_pos = s_win_cnt = 0;
    s_vpos = s_vcnt = 0;
    s_bin_n = 0;
    memset(s_bin_acc, 0, sizeof(s_bin_acc));
    s_bin_start = 0;
}

static void push_vital_bin(void)
{
    for (int j = 0; j < VSC; j++) s_vbuf[j][s_vpos] = s_bin_acc[j] / s_bin_n;
    s_vpos = (s_vpos + 1) % VN;
    if (s_vcnt < VN) s_vcnt++;
}

static void handle_sample(const csi_sample_t *s)
{
    /* Nur einen Pakettyp (CSI-Laenge) verwenden */
    if (s_len_lock == 0) s_len_lock = s->len;
    if (s->len != s_len_lock) {
        if (++s_len_mismatch > 40) {
            ESP_LOGI(TAG, "CSI-Laenge gewechselt %u -> %u", s_len_lock, s->len);
            s_len_lock = s->len;
            s_len_mismatch = 0;
            reset_windows();
        }
        return;
    }
    s_len_mismatch = 0;
    s_nsc = s->n;
    s_rate_cnt++;

    uint32_t sum = 0;
    int cnt = 0;
    for (int i = 0; i < s->n; i++) if (s->amp[i]) { sum += s->amp[i]; cnt++; }
    if (cnt < 8 || sum == 0) return;
    float scale = (float)cnt / (float)sum;         /* 1 / mittlere Amplitude */

    memcpy(s_win[s_win_pos], s->amp, s->n);
    if (s->n < RUVIEW_MAX_SC) memset(&s_win[s_win_pos][s->n], 0, RUVIEW_MAX_SC - s->n);
    s_win_scale[s_win_pos] = scale;
    s_win_pos = (s_win_pos + 1) % WIN_MAX;
    if (s_win_cnt < WIN_MAX) s_win_cnt++;

    /* Vitalsignal auf 10 Hz mitteln */
    if (s_bin_start == 0) s_bin_start = s->ts_us;
    for (int j = 0; j < VSC; j++) {
        uint8_t idx = VSC_IDX[j];
        s_bin_acc[j] += idx < s->n ? s->amp[idx] * scale : 0;
    }
    s_bin_n++;
    int64_t dt = s->ts_us - s_bin_start;
    if (dt >= 100000) {
        int bins = (int)(dt / 100000);
        if (bins > 20) { reset_windows(); return; }       /* zu grosse Luecke */
        for (int b = 0; b < bins; b++) push_vital_bin();  /* Luecken auffuellen */
        memset(s_bin_acc, 0, sizeof(s_bin_acc));
        s_bin_n = 0;
        s_bin_start += (int64_t)bins * 100000;
    }

    ruview_state_t *st = state_lock();
    st->rssi = s->rssi;
    st->csi_packets++;
    state_unlock();
}

static float compute_cv(int win)
{
    int n = s_win_cnt < win ? s_win_cnt : win;
    if (n < 5) return -1;
    float total = 0;
    int valid = 0;
    for (int sc = 1; sc < s_nsc; sc++) {
        float sum = 0, sq = 0, raw = 0;
        for (int i = 0; i < n; i++) {
            int p = (s_win_pos - 1 - i + WIN_MAX) % WIN_MAX;
            float v = s_win[p][sc] * s_win_scale[p];
            raw += s_win[p][sc];
            sum += v;
            sq += v * v;
        }
        if (raw / n < 3.0f) continue;          /* Null-/Rand-Unterträger */
        float mean = sum / n;
        float var = sq / n - mean * mean;
        if (var < 0) var = 0;
        total += sqrtf(var) / mean;
        valid++;
    }
    return valid ? total / valid : -1;
}

static void update_motion(const ruview_config_t *cfg, int64_t now)
{
    int win = cfg->sample_rate_hz;               /* 1 s */
    if (win > WIN_MAX) win = WIN_MAX;
    float cv = compute_cv(win);
    if (cv <= 0) return;

    /* Kalibrierung */
    if (s_calib_active) {
        s_calib_sum += cv;
        s_calib_n++;
        float prog = (float)(now - s_calib_t0) / s_calib_len_us;
        if (prog >= 1.0f) {
            s_calib_active = false;
            if (s_calib_n > 0) {
                ruview_config_t c;
                config_get(&c);
                c.baseline = (float)(s_calib_sum / s_calib_n) * 1.05f;
                config_set(&c);
                s_floor = c.baseline;
                ESP_LOGI(TAG, "Kalibrierung fertig, Grundrauschen %.4f", c.baseline);
            }
            prog = 1.0f;
        }
        ruview_state_t *st = state_lock();
        st->calibrating = s_calib_active;
        st->calib_progress = prog;
        state_unlock();
    }

    /* adaptives Grundrauschen (Minimum-Tracker mit langsamem Anstieg) */
    if (s_floor <= 0) s_floor = cv;
    else if (cv < s_floor) s_floor = s_floor * 0.8f + cv * 0.2f;
    else s_floor *= 1.0005f;

    float floor = cfg->baseline > 0 ? cfg->baseline : s_floor;
    float index = cv / floor;
    float thr = dsp_threshold(cfg->range_m, cfg->sensitivity);
    float level = (index - 1.0f) / (thr - 1.0f) * 50.0f;
    if (level < 0) level = 0;
    if (level > 100) level = 100;
    s_level_ema = s_level_ema * 0.5f + level * 0.5f;

    s_motion_now = !s_calib_active && index > thr;
    if (s_motion_now) s_last_motion_us = now;
    bool was = s_motion_state;
    s_motion_state = (now - s_last_motion_us) < (int64_t)cfg->motion_hold_s * 1000000LL;

    float pres_thr = 1.0f + (thr - 1.0f) * 0.3f;
    s_presence_hist = s_presence_hist * 0.98f + (index > pres_thr ? 0.02f : 0.0f);
    bool presence = s_motion_state || s_presence_hist > 0.25f;

    ruview_state_t *st = state_lock();
    st->motion_index = index;
    st->motion_level = s_level_ema;
    st->motion = s_motion_state;
    st->presence = presence;
    st->noise_floor = floor;
    st->last_motion_us = s_last_motion_us;
    if (s_motion_state && !was) st->motion_events++;
    /* Amplituden-Schnappschuss fuer die App */
    int last = (s_win_pos - 1 + WIN_MAX) % WIN_MAX;
    memcpy(st->amp, s_win[last], RUVIEW_MAX_SC);
    st->amp_n = s_nsc;
    state_unlock();

    if (s_motion_state && !was) netmon_motion_event(s_level_ema);
    if (!s_motion_state && was) netmon_motion_clear();
}

static void detrend_window(int j)
{
    /* chronologisch kopieren, linearen Trend entfernen, Hann-Fenster */
    float sx = 0, sxy = 0;
    const float n = VN, mx = (VN - 1) / 2.0f;
    for (int i = 0; i < VN; i++) {
        s_x[i] = s_vbuf[j][(s_vpos + i) % VN];
        sx += s_x[i];
    }
    float my = sx / n;
    float sxx = 0;
    for (int i = 0; i < VN; i++) {
        sxy += (i - mx) * (s_x[i] - my);
        sxx += (i - mx) * (i - mx);
    }
    float slope = sxy / sxx;
    for (int i = 0; i < VN; i++) s_x[i] = (s_x[i] - my - slope * (i - mx)) * s_hann[i];
}

static float peak_interp(const float *p, int k)
{
    float a = p[k - 1], b = p[k], c = p[k + 1];
    float d = a - 2 * b + c;
    if (fabsf(d) < 1e-12f) return k;
    float off = 0.5f * (a - c) / d;
    if (off > 0.5f) off = 0.5f;
    if (off < -0.5f) off = -0.5f;
    return k + off;
}

static float conf_from_ratio(float r)
{
    float c = (r - 2.0f) / 4.0f;
    return c < 0 ? 0 : (c > 1 ? 1 : c);
}

static void update_vitals(const ruview_config_t *cfg, int64_t now)
{
    ruview_state_t snap;
    state_copy(&snap);

    vitals_state_t vs;
    if (!cfg->vitals_enabled) vs = VITALS_OFF;
    else if (s_vcnt < VN) vs = VITALS_COLLECTING;
    else if (s_motion_state || (now - s_last_motion_us) < 8000000LL) vs = VITALS_MOTION;
    else if (!snap.presence) vs = VITALS_ABSENT;
    else vs = VITALS_OK;

    float br_bpm = 0, br_conf = 0, hr_bpm = 0, hr_conf = 0;
    if (vs == VITALS_OK || vs == VITALS_ABSENT) {
        memset(s_spec, 0, sizeof(s_spec));
        for (int j = 0; j < VSC; j++) {
            if (VSC_IDX[j] >= s_nsc) continue;
            detrend_window(j);
            float p[K_HR_HI + 2];
            float tot = 0;
            for (int k = K_LO - 1; k <= K_HR_HI + 1; k++) {
                float re = 0, im = 0;
                int idx = 0;
                for (int i = 0; i < VN; i++) {
                    re += s_x[i] * s_cos[idx];
                    im -= s_x[i] * s_sin[idx];
                    idx += k;
                    if (idx >= VN) idx -= VN;
                }
                p[k] = re * re + im * im;
                if (k >= K_LO && k <= K_HR_HI) tot += p[k];
            }
            if (tot <= 0) continue;
            for (int k = K_LO - 1; k <= K_HR_HI + 1; k++) s_spec[k] += p[k] / tot;
        }

        /* Atmung */
        int kb = K_LO;
        float mean_b = 0;
        for (int k = K_LO; k <= K_BR_HI; k++) {
            mean_b += s_spec[k];
            if (s_spec[k] > s_spec[kb]) kb = k;
        }
        mean_b /= (K_BR_HI - K_LO + 1);
        if (mean_b > 0) {
            br_conf = conf_from_ratio(s_spec[kb] / mean_b);
            br_bpm = peak_interp(s_spec, kb) * VFS / VN * 60.0f;
        }

        /* Herz: Oberwellen der Atmung ausblenden */
        int kh = -1;
        float mean_h = 0;
        int nh = 0;
        for (int k = K_HR_LO; k <= K_HR_HI; k++) {
            bool harm = false;
            for (int m = 2; m <= 4; m++) if (abs(k - m * kb) <= 1) harm = true;
            if (harm) continue;
            mean_h += s_spec[k];
            nh++;
            if (kh < 0 || s_spec[k] > s_spec[kh]) kh = k;
        }
        if (nh > 0 && kh > 0 && mean_h > 0) {
            mean_h /= nh;
            hr_conf = conf_from_ratio(s_spec[kh] / mean_h) * 0.8f;  /* experimentell */
            hr_bpm = peak_interp(s_spec, kh) * VFS / VN * 60.0f;
        }
        if (vs == VITALS_ABSENT) { br_conf *= 0.3f; hr_conf *= 0.3f; }
    }

    ruview_state_t *st = state_lock();
    st->vitals_state = vs;
    st->vitals_progress = (float)s_vcnt / VN;
    if (vs == VITALS_OK) {
        if (br_conf > 0.1f) {
            st->breath_bpm = (st->breath_bpm > 0 && fabsf(st->breath_bpm - br_bpm) < 6)
                             ? st->breath_bpm * 0.6f + br_bpm * 0.4f : br_bpm;
        }
        if (hr_conf > 0.1f) {
            st->heart_bpm = (st->heart_bpm > 0 && fabsf(st->heart_bpm - hr_bpm) < 10)
                            ? st->heart_bpm * 0.7f + hr_bpm * 0.3f : hr_bpm;
        }
        st->breath_conf = br_conf;
        st->heart_conf = hr_conf;
    } else {
        st->breath_conf = 0;
        st->heart_conf = 0;
        if (vs != VITALS_MOTION) { st->breath_bpm = 0; st->heart_bpm = 0; }
    }
    state_unlock();
}

static void dsp_task(void *arg)
{
    csi_sample_t s;
    int64_t t_motion = 0, t_vitals = 0;
    s_rate_t0 = esp_timer_get_time();
    for (;;) {
        if (xQueueReceive(s_q, &s, pdMS_TO_TICKS(50)) == pdTRUE) handle_sample(&s);

        int64_t now = esp_timer_get_time();
        ruview_config_t cfg;

        if (s_calib_req) {
            s_calib_req = false;
            s_calib_active = true;
            s_calib_t0 = now;
            s_calib_len_us = (int64_t)s_calib_secs * 1000000LL;
            s_calib_sum = 0;
            s_calib_n = 0;
            ruview_state_t *st = state_lock();
            st->calibrating = true;
            st->calib_progress = 0;
            state_unlock();
        }

        if (now - t_motion >= 200000) {             /* 5 Hz */
            t_motion = now;
            config_get(&cfg);
            update_motion(&cfg, now);
        }
        if (now - t_vitals >= 2000000) {            /* 0.5 Hz */
            t_vitals = now;
            config_get(&cfg);
            update_vitals(&cfg, now);
        }
        if (now - s_rate_t0 >= 1000000) {
            float rate = s_rate_cnt * 1e6f / (now - s_rate_t0);
            s_rate_cnt = 0;
            s_rate_t0 = now;
            ruview_state_t *st = state_lock();
            st->csi_rate_hz = rate;
            state_unlock();
        }
    }
}

void dsp_start(void)
{
    for (int i = 0; i < VN; i++) {
        s_cos[i] = cosf(2.0f * (float)M_PI * i / VN);
        s_sin[i] = sinf(2.0f * (float)M_PI * i / VN);
        s_hann[i] = 0.5f - 0.5f * cosf(2.0f * (float)M_PI * i / (VN - 1));
    }
    ruview_config_t cfg;
    config_get(&cfg);
    if (cfg.baseline > 0) s_floor = cfg.baseline;
    s_q = xQueueCreate(48, sizeof(csi_sample_t));
    xTaskCreate(dsp_task, "dsp", 6144, NULL, 4, NULL);
}
