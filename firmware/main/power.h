#pragma once
#include <stdbool.h>

void power_init(void);
/* call every ~500 ms */
void power_update(float dt_s);
void power_reset_energy(void);
/* after a config change (INA219 on/off, pins) */
void power_reconfigure(void);
