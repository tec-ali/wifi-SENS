#pragma once
#include <stdbool.h>

#ifndef VT_MAXN
#define VT_MAXN 256    /* longest analysis window in samples (25.6 s at 10 Hz) */
#endif

typedef struct {
    float br_bpm, br_conf;   /* breaths per minute, confidence 0..1 */
    float hr_bpm, hr_conf;   /* beats per minute, confidence 0..1   */
} vt_result_t;

void vt_init(void);

/* ring:   nsc ring buffers of VT_MAXN samples, pos = next write index
 * n:      how many of the newest samples to use (>= 32)
 * fs:     sample rate in Hz
 * hr_hint: last heart rate (0 = none), used to keep the estimate stable */
void vt_estimate(const float (*ring)[VT_MAXN], int nsc, int pos, int n, float fs,
                 float hr_hint, vt_result_t *out);
