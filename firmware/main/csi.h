#pragma once
#include <stdint.h>
#include <stdbool.h>
#include "state.h"

typedef struct {
    int64_t  ts_us;
    uint16_t len;              /* Rohlaenge, um Pakettypen zu trennen */
    int8_t   rssi;
    uint8_t  n;                /* Anzahl Unterträger                  */
    uint8_t  link;             /* 0 = Router, 1 = Partner-ESP         */
    uint8_t  amp[RUVIEW_MAX_SC];
} csi_sample_t;

/* Startet CSI-Erfassung + Ping-Verkehr zum Router (gw = IPv4, Netzwerk-Byteorder). */
void csi_start(uint32_t gw_addr);
void csi_stop(void);
/* Abtastrate geaendert -> Ping-Intervall neu setzen. */
void csi_set_rate(uint16_t hz);
bool csi_running(void);
/* Partner-MAC fuer die zweite Messstrecke (NULL = keine) */
void csi_set_partner(const uint8_t *mac);
