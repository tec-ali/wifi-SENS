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
    /* motion */
    float    motion_index;     /* ratio to the noise floor             */
    float    motion_level;     /* 0..100, 50 = trigger threshold       */
    bool     motion;
    bool     presence;
    char     presence_src[8];  /* why present: motion, micro, breath, "" */
    uint32_t motion_events;
    int64_t  last_motion_us;
    float    noise_floor;
    uint32_t auto_recal;      /* automatic recalibrations */

    /* vitals */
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

    /* power */
    float    voltage_v, current_ma, power_mw, energy_mwh;
    bool     power_measured;

    /* measurement links: 0 = router, 1 = partner ESP */
    float    link_level[2];
    float    link_index[2];
    bool     link_motion[2];
    float    link_rate[2];
    float    link_breath_conf[2];

    /* partner */
    bool     partner_configured;
    bool     partner_seen;          /* ESP-NOW packets within the last 5 s */
    int64_t  partner_seen_us;
    int8_t   partner_rssi;
    float    partner_their_level;   /* what the partner measures itself */
    bool     partner_their_motion;
    bool     partner_their_presence;
    char     partner_name[24];

    /* network */
    float    gw_rtt_ms;
    float    gw_loss_pct;
    bool     internet_ok;
    int      internet_ms;
    bool     ntfy_ok;
    char     ntfy_err[64];   /* last push error, empty when OK */
} ruview_state_t;

void state_init(void);
ruview_state_t *state_lock(void);
void state_unlock(void);
void state_copy(ruview_state_t *out);
