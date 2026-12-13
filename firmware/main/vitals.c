/*
 * Breathing and heart rate from the CSI amplitude of several subcarriers.
 *
 *  - Uses only the data since the last motion (motion ruins the spectrum),
 *    so a result is ready ~12 s after someone sits still instead of ~30 s.
 *  - Zero-padded DFT on a 1024-point grid + parabolic interpolation:
 *    about 0.6 breaths/min and 1.2 beats/min grid instead of 2.3.
 *  - Every subcarrier is weighted by how clearly it shows a rhythm, so the
 *    few subcarriers that "see" the chest dominate instead of being drowned
 *    by the noisy ones.
 *  - Integer DFT (the ESP32-C6 has no floating point unit), cheap enough to
 *    run every second on all 16 subcarriers.
 *  - Breathing harmonics are removed from the heart band; the heart rate is
 *    taken from the subcarriers that also show breathing clearly (chest).
 */
#include "vitals.h"
#include <math.h>
#include <string.h>
#include <stdint.h>

#define NFFT     1024
#define BR_K0    10      /* 0.098 Hz =  5.9 /min (at 10 Hz) */
#define BR_K1    62      /* 0.605 Hz = 36.3 /min */
#define HR_K0    76      /* 0.742 Hz = 44.5 /min */
#define HR_K1    256     /* 2.5 Hz   = 150 /min  */
#define HR_STEP  2
#define NBR      (BR_K1 - BR_K0 + 1)
#define NHR      ((HR_K1 - HR_K0) / HR_STEP + 1)

static int16_t s_cos[NFFT];            /* Q12 */
static float   s_hann[VT_MAXN];
static int     s_hann_n;
static float   s_tmp[VT_MAXN];
static int16_t s_q[VT_MAXN];
static float   s_br[NBR + 2], s_hr[NHR + 2];
static float   s_pb[NBR], s_ph[NHR];

void vt_init(void)
{
    for (int i = 0; i < NFFT; i++) s_cos[i] = (int16_t)lrintf(4095.0f * cosf(2.0f * (float)M_PI * i / NFFT));
    s_hann_n = 0;
}

static void make_hann(int n)
{
    if (n == s_hann_n) return;
    for (int i = 0; i < n; i++) s_hann[i] = 0.5f - 0.5f * cosf(2.0f * (float)M_PI * i / (n - 1));
    s_hann_n = n;
}

/* power at bin k of the int16 signal (zero-padded to NFFT) */
static float bin_power(int n, int k)
{
    int32_t re = 0, im = 0;
    int idx = 0;
    for (int i = 0; i < n; i++) {
        re += s_q[i] * s_cos[idx];
        im -= s_q[i] * s_cos[(idx - NFFT / 4) & (NFFT - 1)];   /* sin = cos shifted */
        idx = (idx + k) & (NFFT - 1);
    }
    float r = (float)re, m = (float)im;
    return r * r + m * m;
}

static float interp(const float *p, int i, int len)
{
    if (i <= 0 || i >= len - 1) return (float)i;
    float a = p[i - 1], b = p[i], c = p[i + 1];
    float d = a - 2 * b + c;
    if (fabsf(d) < 1e-20f) return (float)i;
    float off = 0.5f * (a - c) / d;
    if (off > 0.5f) off = 0.5f;
    if (off < -0.5f) off = -0.5f;
    return i + off;
}

/* peak-to-mean ratio of a band, 0..1 */
static float conf_from_ratio(float r)
{
    float c = (r - 2.0f) / 4.0f;
    return c < 0 ? 0 : (c > 1 ? 1 : c);
}

static float clarity_weight(const float *p, int len)
{
    float mx = 0, sum = 0;
    for (int i = 0; i < len; i++) { sum += p[i]; if (p[i] > mx) mx = p[i]; }
    if (sum <= 0) return 0;
    float r = mx / (sum / len) - 1.5f;
    if (r < 0) r = 0;
    if (r > 6) r = 6;
    return 0.05f + r * r;
}

void vt_estimate(const float (*ring)[VT_MAXN], int nsc, int pos, int n, float fs,
                 float hr_hint, vt_result_t *out)
{
    memset(out, 0, sizeof(*out));
    if (n > VT_MAXN) n = VT_MAXN;
    if (n < 32) return;
    make_hann(n);
    memset(s_br, 0, sizeof(s_br));
    memset(s_hr, 0, sizeof(s_hr));
    float wsum_b = 0, wsum_h = 0;

    for (int j = 0; j < nsc; j++) {
        /* newest n samples, oldest first */
        float sx = 0;
        for (int i = 0; i < n; i++) {
            s_tmp[i] = ring[j][(pos - n + i + VT_MAXN) % VT_MAXN];
            sx += s_tmp[i];
        }
        /* remove mean + linear + quadratic trend (slow drift of the radio
         * channel would otherwise look like very slow breathing), apply window */
        float my = sx / n, mx = (n - 1) / 2.0f, m2 = 0;
        for (int i = 0; i < n; i++) m2 += (i - mx) * (i - mx);
        m2 /= n;
        float s1 = 0, s11 = 0, s2 = 0, s22 = 0;
        for (int i = 0; i < n; i++) {
            float t = i - mx, q = t * t - m2, y = s_tmp[i] - my;
            s1 += t * y; s11 += t * t; s2 += q * y; s22 += q * q;
        }
        float b1 = s11 > 0 ? s1 / s11 : 0, b2 = s22 > 0 ? s2 / s22 : 0, amax = 0;
        for (int i = 0; i < n; i++) {
            float t = i - mx;
            s_tmp[i] = (s_tmp[i] - my - b1 * t - b2 * (t * t - m2)) * s_hann[i];
            if (fabsf(s_tmp[i]) > amax) amax = fabsf(s_tmp[i]);
        }
        if (amax <= 0) continue;
        /* keep the integer DFT inside 32 bit for long windows */
        float sc = (n <= 256 ? 1023.0f : 511.0f) / amax;
        for (int i = 0; i < n; i++) s_q[i] = (int16_t)lrintf(s_tmp[i] * sc);

        float tb = 0, th = 0;
        for (int k = 0; k < NBR; k++) { s_pb[k] = bin_power(n, BR_K0 + k); tb += s_pb[k]; }
        for (int k = 0; k < NHR; k++) { s_ph[k] = bin_power(n, HR_K0 + k * HR_STEP); th += s_ph[k]; }

        float wb = tb > 0 ? clarity_weight(s_pb, NBR) : 0;
        if (tb > 0) {
            float w = wb;
            for (int k = 0; k < NBR; k++) s_br[k] += w * s_pb[k] / tb;
            wsum_b += w;
        }
        if (th > 0) {
            /* the heartbeat is strongest where the chest is: weight each
             * subcarrier by how clearly it shows breathing AND a heart peak */
            float w = wb * clarity_weight(s_ph, NHR);
            for (int k = 0; k < NHR; k++) s_hr[k] += w * s_ph[k] / th;
            wsum_h += w;
        }
    }
    if (wsum_b <= 0) return;

    /* breathing */
    /* the very first bins mostly hold leftover drift: only accept a real
     * local maximum inside the band */
    int kb = 1;
    float mean = 0;
    for (int k = 0; k < NBR; k++) mean += s_br[k];
    for (int k = 1; k < NBR - 1; k++)
        if (s_br[k] >= s_br[k - 1] && s_br[k] >= s_br[k + 1] && s_br[k] > s_br[kb]) kb = k;
    mean /= NBR;
    float fb = (BR_K0 + interp(s_br, kb, NBR)) * fs / NFFT;
    out->br_bpm = fb * 60.0f;
    out->br_conf = mean > 0 ? conf_from_ratio(s_br[kb] / mean) : 0;

    /* heart: skip breathing harmonics, prefer the area of the last result */
    if (wsum_h <= 0) return;
    int kh = -1;
    float hmean = 0, best = -1;
    int nh = 0;
    for (int k = 0; k < NHR; k++) {
        float f = (HR_K0 + k * HR_STEP) * fs / NFFT;
        bool harm = false;
        for (int m = 2; m <= 6; m++) if (fabsf(f - m * fb) < 2.5f * HR_STEP * fs / NFFT) harm = true;
        if (harm) continue;
        hmean += s_hr[k];
        nh++;
        float score = s_hr[k];
        if (hr_hint > 0) {
            float d = (f * 60.0f - hr_hint) / 12.0f;
            score *= 1.0f + 0.6f * expf(-d * d);
        }
        if (score > best) { best = score; kh = k; }
    }
    if (kh < 0 || nh == 0) return;
    hmean /= nh;
    out->hr_bpm = (HR_K0 + interp(s_hr, kh, NHR) * HR_STEP) * fs / NFFT * 60.0f;
    out->hr_conf = hmean > 0 ? conf_from_ratio(s_hr[kh] / hmean) * 0.8f : 0;
}
