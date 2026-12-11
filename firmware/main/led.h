#pragma once
#include <stdint.h>

void  led_init(void);
/* sets the LED according to state (called from the main loop, ~10 Hz) */
void  led_tick(void);
void  led_identify(uint16_t seconds);
float led_current_ma(void);
