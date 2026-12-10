#pragma once
#include <stdbool.h>

void netmon_start(void);
/* Bewegung erkannt -> ntfy-Push (mit Abklingzeit) */
void netmon_motion_event(float level);
/* Bewegung beendet -> Status fuer Fernzugriff */
void netmon_motion_clear(void);
/* Status sofort senden (z. B. nach Konfig-Aenderung) */
void netmon_status_now(void);
/* Testnachricht senden */
void netmon_test_notification(void);
