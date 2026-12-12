/*
 * Signal processing for WiFi CSI, up to two measurement links:
 *   link 0: router -> sensor (ping replies)
 *   link 1: partner sensor -> sensor (ESP-NOW, when paired)
 *
 *  - Motion: coefficient of variation of the (per-packet normalized)
 *    subcarrier amplitudes over a 1 s window, relative to the noise floor.
 *  - Breathing / heart rate: amplitude series of 16 subcarriers averaged to
 *    10 Hz, 25.6 s window, Hann window + DFT over the frequency bands,
 *    normalized power spectra are summed (phase independent).
 *  - Fusion: motion/presence if any link fires; vitals from the link with
 *    the higher signal confidence.
 *
 *  Heart rate from CSI amplitudes is experimental.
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

#define NLINKS      2
#define WIN_MAX     100
#define VFS         10.0f
#define VN          256
#define VSC         16
#define K_LO        3
#define K_BR_HI     15
#define K_HR_LO     19
#define K_HR_HI     51
/* Continuous "motion" for this long -> the noise floor has changed
 * (router moved, fan, device repositioned ...) -> recalibrate automatically */
#define STUCK_US    (180LL * 1000000LL)

static const uint8_t VSC_IDX[VSC] = { 2, 5, 8, 11, 14, 17, 20, 23, 40, 43, 46, 49, 52, 55, 58, 61 };

typedef struct {
    /* motion window */
    uint8_t  win[WIN_MAX][RUVIEW_MAX_SC];
    float    win_scale[WIN_MAX];
    int      win_pos, win_cnt, nsc;
    uint16_t len_lock;
    int      len_mismatch;
    int64_t  last_sample_us;
    /* vital signal */
    float    vbuf[VSC][VN];
    int      vpos, vcnt;
    float    bin_acc[VSC];
    int      bin_n;
    int64_t  bin_start;
    /* state */
    float    floor;
    float    level_ema;
    float    index;
    bool     motion_now;
    int64_t  last_motion_us;
    float    presence_hist;
    float    still_hist;      /* share of time with tiny (sub-motion) changes */
    int      br_hits;         /* consecutive confident breathing results */
    int64_t  over_since;      /* since when continuously above threshold */
    float    over_cv;         /* mean value during that time */
    uint32_t rate_cnt;
    float    rate;
    /* vitals results */
    vitals_state_t vstate;
    float    br_bpm, br_conf, hr_bpm, hr_conf;
    /* calibration */
    double   calib_sum;
    int      calib_n;
} link_t;

static link_t s_link[NLINKS];
static QueueHandle_t s_q;
static float   s_cos[VN], s_sin[VN], s_hann[VN];
static float   s_x[VN];
static float   s_spec[K_HR_HI + 2];

static bool    s_motion_state;
static int64_t s_last_motion_us = -100000000LL;
static int64_t s_last_micro_us = -100000000000LL;   /* still mode: last tiny change */
static int64_t s_last_breath_us = -100000000000LL;  /* still mode: last clear breathing */
static int64_t s_rate_t0;
static float   s_br_bpm, s_hr_bpm;

static volatile bool s_calib_req;
static volatile uint16_t s_calib_secs;
static bool    s_calib_active;
static int64_t s_calib_t0, s_calib_len_us;

float dsp_threshold(float range_m, uint8_t sensitivity)
{
    float eff = 0.6f * (range_m / 10.0f) + 0.4f * (sensitivity / 100.0f);
    if (eff < 0) eff = 0;
    if (eff > 1) eff = 1;
    return 6.0f - 4.8f * eff;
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
    cfg.baseline_partner = 0;
    config_set(&cfg);
    for (int i = 0; i < NLINKS; i++) s_link[i].floor = -1;
}

static void reset_windows(link_t *L)
{
    L->win_pos = L->win_cnt = 0;
    L->vpos = L->vcnt = 0;
    L->bin_n = 0;
    memset(L->bin_acc, 0, sizeof(L->bin_acc));
    L->bin_start = 0;
}

static void push_vital_bin(link_t *L)
{
    for (int j = 0; j < VSC; j++) L->vbuf[j][L->vpos] = L->bin_acc[j] / L->bin_n;
    L->vpos = (L->vpos + 1) % VN;
    if (L->vcnt < VN) L->vcnt++;
}

static void handle_sample(const csi_sample_t *s)
{
    if (s->link >= NLINKS) return;
    link_t *L = &s_link[s->link];

    if (L->len_lock == 0) L->len_lock = s->len;
    if (s->len != L->len_lock) {
        if (++L->len_mismatch > 40) {
            L->len_lock = s->len;
            L->len_mismatch = 0;
            reset_windows(L);
        }
        return;
    }
    L->len_mismatch = 0;
    L->nsc = s->n;
    L->rate_cnt++;
    L->last_sample_us = s->ts_us;

    uint32_t sum = 0;
    int cnt = 0;
    for (int i = 0; i < s->n; i++) if (s->amp[i]) { sum += s->amp[i]; cnt++; }
    if (cnt < 8 || sum == 0) return;
    float scale = (float)cnt / (float)sum;

    memcpy(L->win[L->win_pos], s->amp, s->n);
    if (s->n < RUVIEW_MAX_SC) memset(&L->win[L->win_pos][s->n], 0, RUVIEW_MAX_SC - s->n);
    L->win_scale[L->win_pos] = scale;
    L->win_pos = (L->win_pos + 1) % WIN_MAX;
    if (L->win_cnt < WIN_MAX) L->win_cnt++;

    if (L->bin_start == 0) L->bin_start = s->ts_us;
    for (int j = 0; j < VSC; j++) {
        uint8_t idx = VSC_IDX[j];
        L->bin_acc[j] += idx < s->n ? s->amp[idx] * scale : 0;
    }
    L->bin_n++;
    int64_t dt = s->ts_us - L->bin_start;
    if (dt >= 100000) {
        int bins = (int)(dt / 100000);
        if (bins > 20) { reset_windows(L); return; }
        for (int b = 0; b < bins; b++) push_vital_bin(L);
        memset(L->bin_acc, 0, sizeof(L->bin_acc));
        L->bin_n = 0;
        L->bin_start += (int64_t)bins * 100000;
    }

    if (s->link == 0) {
        ruview_state_t *st = state_lock();
        st->rssi = s->rssi;
        st->csi_packets++;
        state_unlock();
    }
}

static float compute_cv(link_t *L, int win)
{
    int n = L->win_cnt < win ? L->win_cnt : win;
    if (n < 5) return -1;
    float total = 0;
    int valid = 0;
    for (int sc = 1; sc < L->nsc; sc++) {
        float sum = 0, sq = 0, raw = 0;
        for (int i = 0; i < n; i++) {
            int p = (L->win_pos - 1 - i + WIN_MAX) % WIN_MAX;
            float v = L->win[p][sc] * L->win_scale[p];
            raw += L->win[p][sc];
            sum += v;
            sq += v * v;
        }
        if (raw / n < 3.0f) continue;
        float mean = sum / n;
        float var = sq / n - mean * mean;
        if (var < 0) var = 0;
        total += sqrtf(var) / mean;
        valid++;
    }
    return valid ? total / valid : -1;
}

/* Motion of one link; returns false if the link has no data */
static bool update_link_motion(int li, const ruview_config_t *cfg, int64_t now, float thr)
{
    link_t *L = &s_link[li];
    if (now - L->last_sample_us > 2000000LL) {        /* no packets */
        L->level_ema *= 0.8f;
        L->motion_now = false;
        L->presence_hist *= 0.98f;
        return false;
    }
    int win = li == 0 ? cfg->sample_rate_hz : 25;      /* partner sends ~25/s */
    if (win > WIN_MAX) win = WIN_MAX;
    float cv = compute_cv(L, win);
    if (cv <= 0) return false;

    if (s_calib_active) { L->calib_sum += cv; L->calib_n++; }

    if (L->floor <= 0) L->floor = cv;
    else if (cv < L->floor) L->floor = L->floor * 0.8f + cv * 0.2f;
    else L->floor *= cfg->still_presence ? 1.0005f : 1.002f;  /* slower in still mode so a sitting person is not learned as "empty" */

    float base = li == 0 ? cfg->baseline : cfg->baseline_partner;
    float floor = base > 0 ? base : L->floor;
    L->index = cv / floor;
    float level = (L->index - 1.0f) / (thr - 1.0f) * 50.0f;
    if (level < 0) level = 0;
    if (level > 100) level = 100;
    L->level_ema = L->level_ema * 0.5f + level * 0.5f;
    L->motion_now = !s_calib_active && L->index > thr;

    /* Self-healing: being above the threshold continuously for minutes is
     * practically always a changed noise floor, not real motion. */
    if (L->motion_now) {
        if (L->over_since == 0) { L->over_since = now; L->over_cv = cv; }
        else L->over_cv = L->over_cv * 0.98f + cv * 0.02f;
        if (now - L->over_since > STUCK_US) {
            float nb = L->over_cv * 1.05f;
            ruview_config_t c;
            config_get(&c);
            if (li == 0) c.baseline = nb; else c.baseline_partner = nb;
            config_set(&c);
            L->floor = L->over_cv;
            L->index = cv / nb;
            L->level_ema = 0;
            L->motion_now = false;
            L->over_since = 0;
            ruview_state_t *st = state_lock();
            st->auto_recal++;
            state_unlock();
            ESP_LOGW(TAG, "Link %d: continuous motion -> auto-recalibrated (%.4f)", li, nb);
        }
    } else {
        L->over_since = 0;
    }
    if (L->motion_now) L->last_motion_us = now;
    float pres_thr = 1.0f + (thr - 1.0f) * 0.3f;
    L->presence_hist = L->presence_hist * 0.98f + (L->index > pres_thr ? 0.02f : 0.0f);
    /* still mode: much lower bar, longer memory (~40 s) */
    float still_thr = 1.0f + (thr - 1.0f) * 0.12f;
    L->still_hist = L->still_hist * 0.995f + (L->index > still_thr ? 0.005f : 0.0f);
    return true;
}

static void update_motion(const ruview_config_t *cfg, int64_t now)
{
    float thr = dsp_threshold(cfg->range_m, cfg->sensitivity);
    bool have[NLINKS];
    for (int i = 0; i < NLINKS; i++) have[i] = update_link_motion(i, cfg, now, thr);

    /* finish calibration */
    if (s_calib_active) {
        float prog = (float)(now - s_calib_t0) / s_calib_len_us;
        if (prog >= 1.0f) {
            s_calib_active = false;
            ruview_config_t c;
            config_get(&c);
            if (s_link[0].calib_n > 0) c.baseline = (float)(s_link[0].calib_sum / s_link[0].calib_n) * 1.05f;
            if (s_link[1].calib_n > 0) c.baseline_partner = (float)(s_link[1].calib_sum / s_link[1].calib_n) * 1.05f;
            config_set(&c);
            ESP_LOGI(TAG, "Calibration done: router %.4f, partner %.4f", c.baseline, c.baseline_partner);
            prog = 1.0f;
        }
        ruview_state_t *st = state_lock();
        st->calibrating = s_calib_active;
        st->calib_progress = prog;
        state_unlock();
    }

    /* Fusion */
    bool any_now = false, presence = false;
    float level = 0;
    for (int i = 0; i < NLINKS; i++) {
        if (!have[i] && s_link[i].level_ema < 1) continue;
        if (s_link[i].motion_now) any_now = true;
        if (s_link[i].level_ema > level) level = s_link[i].level_ema;
        if (s_link[i].presence_hist > 0.25f) presence = true;
    }
    if (any_now) s_last_motion_us = now;
    bool was = s_motion_state;
    s_motion_state = (now - s_last_motion_us) < (int64_t)cfg->motion_hold_s * 1000000LL;
    const char *src = s_motion_state ? "motion" : (presence ? "micro" : "");
    presence = presence || s_motion_state;

    /* Still mode: a person who sits, reads or sleeps hardly moves. Keep
     * "present" while there are tiny changes or a breathing rhythm, and for
     * still_hold_s after the last such sign. */
    if (cfg->still_presence && !s_calib_active) {
        for (int i = 0; i < NLINKS; i++) {
            if (have[i] && s_link[i].still_hist > 0.3f) s_last_micro_us = now;
        }
        int64_t hold = (int64_t)cfg->still_hold_s * 1000000LL;
        if (!presence) {
            if (now - s_last_breath_us < hold) { presence = true; src = "breath"; }
            else if (now - s_last_micro_us < hold) { presence = true; src = "micro"; }
            else if (s_last_motion_us > 0 && now - s_last_motion_us < hold) { presence = true; src = "motion"; }
        }
    }

    link_t *L0 = &s_link[0];
    ruview_state_t *st = state_lock();
    st->motion_index = L0->index > s_link[1].index ? L0->index : s_link[1].index;
    st->motion_level = level;
    st->motion = s_motion_state;
    st->presence = presence;
    strlcpy(st->presence_src, presence ? src : "", sizeof(st->presence_src));
    st->noise_floor = cfg->baseline > 0 ? cfg->baseline : L0->floor;
    st->last_motion_us = s_last_motion_us;
    for (int i = 0; i < NLINKS; i++) {
        st->link_level[i] = s_link[i].level_ema;
        st->link_index[i] = s_link[i].index;
        st->link_motion[i] = (now - s_link[i].last_motion_us) < (int64_t)cfg->motion_hold_s * 1000000LL;
        st->link_rate[i] = s_link[i].rate;
    }
    if (s_motion_state && !was) st->motion_events++;
    int last = (L0->win_pos - 1 + WIN_MAX) % WIN_MAX;
    memcpy(st->amp, L0->win[last], RUVIEW_MAX_SC);
    st->amp_n = L0->nsc;
    state_unlock();

    if (s_motion_state && !was) netmon_motion_event(level);
    if (!s_motion_state && was) netmon_motion_clear();
}

static void detrend_window(link_t *L, int j)
{
    float sx = 0, sxy = 0;
    const float n = VN, mx = (VN - 1) / 2.0f;
    for (int i = 0; i < VN; i++) {
        s_x[i] = L->vbuf[j][(L->vpos + i) % VN];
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

static void link_vitals(link_t *L, bool presence, int64_t now)
{
    L->br_bpm = L->br_conf = L->hr_bpm = L->hr_conf = 0;
    if (L->vcnt < VN) { L->vstate = VITALS_COLLECTING; return; }
    if (now - L->last_sample_us > 2000000LL) { L->vstate = VITALS_COLLECTING; return; }
    if (s_motion_state || (now - s_last_motion_us) < 8000000LL) { L->vstate = VITALS_MOTION; return; }
    L->vstate = presence ? VITALS_OK : VITALS_ABSENT;

    memset(s_spec, 0, sizeof(s_spec));
    for (int j = 0; j < VSC; j++) {
        if (VSC_IDX[j] >= L->nsc) continue;
        detrend_window(L, j);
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

    int kb = K_LO;
    float mean_b = 0;
    for (int k = K_LO; k <= K_BR_HI; k++) {
        mean_b += s_spec[k];
        if (s_spec[k] > s_spec[kb]) kb = k;
    }
    mean_b /= (K_BR_HI - K_LO + 1);
    if (mean_b > 0) {
        L->br_conf = conf_from_ratio(s_spec[kb] / mean_b);
        L->br_bpm = peak_interp(s_spec, kb) * VFS / VN * 60.0f;
    }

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
        L->hr_conf = conf_from_ratio(s_spec[kh] / mean_h) * 0.8f;
        L->hr_bpm = peak_interp(s_spec, kh) * VFS / VN * 60.0f;
    }
    /* still mode: a clear breathing rhythm is a sign of a person */
    bool breath = L->br_conf >= 0.6f && L->br_bpm >= 6.0f && L->br_bpm <= 30.0f;
    L->br_hits = breath ? L->br_hits + 1 : 0;
    if (L->br_hits >= 3) s_last_breath_us = now;
    if (L->vstate == VITALS_ABSENT) { L->br_conf *= 0.3f; L->hr_conf *= 0.3f; }
}

static void update_vitals(const ruview_config_t *cfg, int64_t now)
{
    ruview_state_t snap;
    state_copy(&snap);

    if (!cfg->vitals_enabled) {
        ruview_state_t *st = state_lock();
        st->vitals_state = VITALS_OFF;
        st->breath_conf = st->heart_conf = 0;
        state_unlock();
        return;
    }
    for (int i = 0; i < NLINKS; i++) link_vitals(&s_link[i], snap.presence, now);

    /* pick the best link */
    int best = 0;
    if (s_link[1].vstate == VITALS_OK && s_link[1].br_conf > s_link[0].br_conf) best = 1;
    link_t *B = &s_link[best];

    ruview_state_t *st = state_lock();
    st->vitals_state = s_link[0].vstate;
    if (B->vstate == VITALS_OK) st->vitals_state = VITALS_OK;
    st->vitals_progress = (float)s_link[0].vcnt / VN;
    for (int i = 0; i < NLINKS; i++) st->link_breath_conf[i] = s_link[i].br_conf;
    if (B->vstate == VITALS_OK) {
        if (B->br_conf > 0.1f) {
            s_br_bpm = (s_br_bpm > 0 && fabsf(s_br_bpm - B->br_bpm) < 6) ? s_br_bpm * 0.6f + B->br_bpm * 0.4f : B->br_bpm;
        }
        if (B->hr_conf > 0.1f) {
            s_hr_bpm = (s_hr_bpm > 0 && fabsf(s_hr_bpm - B->hr_bpm) < 10) ? s_hr_bpm * 0.7f + B->hr_bpm * 0.3f : B->hr_bpm;
        }
        st->breath_bpm = s_br_bpm;
        st->heart_bpm = s_hr_bpm;
        st->breath_conf = B->br_conf;
        st->heart_conf = B->hr_conf;
    } else {
        st->breath_conf = 0;
        st->heart_conf = 0;
        if (st->vitals_state != VITALS_MOTION) { s_br_bpm = s_hr_bpm = 0; st->breath_bpm = st->heart_bpm = 0; }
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
            for (int i = 0; i < NLINKS; i++) { s_link[i].calib_sum = 0; s_link[i].calib_n = 0; }
            ruview_state_t *st = state_lock();
            st->calibrating = true;
            st->calib_progress = 0;
            state_unlock();
        }
        if (now - t_motion >= 200000) {
            t_motion = now;
            config_get(&cfg);
            update_motion(&cfg, now);
        }
        if (now - t_vitals >= 2000000) {
            t_vitals = now;
            config_get(&cfg);
            update_vitals(&cfg, now);
        }
        if (now - s_rate_t0 >= 1000000) {
            float dt = (now - s_rate_t0) / 1e6f;
            for (int i = 0; i < NLINKS; i++) {
                s_link[i].rate = s_link[i].rate_cnt / dt;
                s_link[i].rate_cnt = 0;
            }
            s_rate_t0 = now;
            ruview_state_t *st = state_lock();
            st->csi_rate_hz = s_link[0].rate;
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
    for (int i = 0; i < NLINKS; i++) {
        s_link[i].floor = -1;
        s_link[i].last_motion_us = -100000000LL;
    }
    if (cfg.baseline > 0) s_link[0].floor = cfg.baseline;
    if (cfg.baseline_partner > 0) s_link[1].floor = cfg.baseline_partner;
    s_q = xQueueCreate(64, sizeof(csi_sample_t));
    xTaskCreate(dsp_task, "dsp", 6144, NULL, 4, NULL);
}
