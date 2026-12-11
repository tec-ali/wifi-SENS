#pragma once
#include <stdbool.h>
#include <stdint.h>

#define RUVIEW_MAX_SC 64

typedef enum {
    VITALS_OFF = 0,
    VITALS_COLLECTING,
    VITALS_ABSENT,
    VITALS_MOTION,
    VITALS_OK,
} vitals_state_t;

typedef struct {
    /* Bewegung */
    float    motion_index;     /* Verhaeltnis zum Grundrauschen          */
    float    motion_level;     /* 0..100, 50 = Ausloese-Schwelle         */
    bool     motion;
    bool     presence;
    uint32_t motion_events;
    int64_t  last_motion_us;
    float    noise_floor;
    uint32_t auto_recal;      /* automatische Nachkalibrierungen */

    /* Vitalwerte */
    vitals_state_t vitals_state;
    float    vitals_progress;
    float    breath_bpm, breath_conf;
    float    heart_bpm,  heart_conf;

    /* CSI */
    float    csi_rate_hz;
    uint32_t csi_packets;
    int8_t   rssi;
    uint8_t  amp[RUVIEW_MAX_SC];
    uint8_t  amp_n;
    bool     calibrating;
    float    calib_progress;

    /* Strom */
    float    voltage_v, current_ma, power_mw, energy_mwh;
    bool     power_measured;

    /* Messstrecken: 0 = Router, 1 = Partner-ESP */
    float    link_level[2];
    float    link_index[2];
    bool     link_motion[2];
    float    link_rate[2];
    float    link_breath_conf[2];

    /* Partner */
    bool     partner_configured;
    bool     partner_seen;          /* ESP-NOW-Pakete in den letzten 5 s */
    int64_t  partner_seen_us;
    int8_t   partner_rssi;
    float    partner_their_level;   /* was der Partner selbst misst */
    bool     partner_their_motion;
    bool     partner_their_presence;
    char     partner_name[24];

    /* Netz */
    float    gw_rtt_ms;
    float    gw_loss_pct;
    bool     internet_ok;
    int      internet_ms;
    bool     ntfy_ok;
} ruview_state_t;

void state_init(void);
ruview_state_t *state_lock(void);
void state_unlock(void);
void state_copy(ruview_state_t *out);
