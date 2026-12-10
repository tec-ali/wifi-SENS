#pragma once
#include <stdint.h>

void  led_init(void);
/* setzt die LED gemaess Zustand (vom Hauptloop aufgerufen, ~10 Hz) */
void  led_tick(void);
void  led_identify(uint16_t seconds);
float led_current_ma(void);
