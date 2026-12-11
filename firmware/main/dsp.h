#pragma once
#include "csi.h"

void dsp_start(void);
void dsp_push_sample(const csi_sample_t *s);   /* from the WiFi task, non-blocking */
void dsp_start_calibration(uint16_t seconds);
void dsp_reset_calibration(void);
/* Trigger threshold (motion index) from range + sensitivity */
float dsp_threshold(float range_m, uint8_t sensitivity);
