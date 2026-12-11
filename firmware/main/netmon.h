#pragma once
#include <stdbool.h>

void netmon_start(void);
/* motion detected -> ntfy push (with cooldown) */
void netmon_motion_event(float level);
/* motion ended -> status for remote access */
void netmon_motion_clear(void);
/* send status now (e.g. after a config change) */
void netmon_status_now(void);
/* send a test message */
void netmon_test_notification(void);
