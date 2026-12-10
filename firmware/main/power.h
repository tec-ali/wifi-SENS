#pragma once
#include <stdbool.h>

void power_init(void);
/* alle ~500 ms aufrufen */
void power_update(float dt_s);
void power_reset_energy(void);
/* nach Konfig-Aenderung (INA219 an/aus, Pins) */
void power_reconfigure(void);
