#pragma once
#include <stdbool.h>

void netmon_start(void);
/* Bewegung erkannt -> ntfy-Push (mit Abklingzeit) */
void netmon_motion_event(float level);
/* Testnachricht senden */
void netmon_test_notification(void);
