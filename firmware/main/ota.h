#pragma once
#include <stdbool.h>

/* Firmware updates from the GitHub releases (over the air).
 * The sensor checks for a new release, downloads it in the background into
 * the free app slot and only switches to it when the user taps "Install". */

typedef struct {
    char state[12];     /* idle, checking, current, downloading, ready, installing, failed */
    char latest[16];    /* newest version on GitHub, "" if unknown */
    int  progress;      /* download progress 0..100 */
    char err[64];       /* last error */
} ota_info_t;

void ota_start(void);
void ota_check_now(void);
bool ota_install(void);          /* false if no update is ready */
void ota_get_info(ota_info_t *out);
