#pragma once
#include <stdint.h>
#include <stdbool.h>
#include "state.h"

typedef struct {
    int64_t  ts_us;
    uint16_t len;              /* raw length, to separate packet types */
    int8_t   rssi;
    uint8_t  n;                /* number of subcarriers              */
    uint8_t  link;             /* 0 = router, 1 = partner ESP        */
    uint8_t  amp[RUVIEW_MAX_SC];
} csi_sample_t;

/* Starts CSI capture + ping traffic to the router (gw = IPv4, network byte order). */
void csi_start(uint32_t gw_addr);
void csi_stop(void);
/* Sample rate changed -> reset the ping interval. */
void csi_set_rate(uint16_t hz);
bool csi_running(void);
/* Partner MAC for the second measurement link (NULL = none) */
void csi_set_partner(const uint8_t *mac);
