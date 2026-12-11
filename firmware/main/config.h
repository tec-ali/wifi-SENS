#pragma once
#include <stdbool.h>
#include <stdint.h>
#include "esp_err.h"

#define RUVIEW_FW_VERSION "1.4.4"

typedef struct {
    char     device_name[32];
    char     wifi_ssid[33];
    char     wifi_pass[65];

    /* capture */
    float    range_m;          /* desired range 0.5 .. 10 m          */
    uint8_t  sensitivity;      /* 1 .. 100                              */
    uint16_t sample_rate_hz;   /* CSI sample rate 10 .. 100 Hz        */
    int8_t   tx_power_dbm;     /* 2 .. 20 dBm                           */
    uint16_t motion_hold_s;    /* motion stays "active" this long     */
    bool     vitals_enabled;   /* compute breathing/heart rate        */
    float    baseline;         /* calibrated noise floor, 0 = auto    */

    /* device */
    bool     led_enabled;
    uint8_t  led_brightness;   /* 1 .. 100 %                            */

    /* notifications (ntfy) */
    char     ntfy_server[64];
    char     ntfy_topic[64];
    uint16_t notify_cooldown_s;

    /* power */
    bool     ina219_enabled;
    uint8_t  ina219_sda;
    uint8_t  ina219_scl;
    float    ina219_shunt_ohm;
    float    supply_voltage;   /* for the estimate without a sensor   */

    /* remote access: status to <ntfy_topic>-status (since v1.2, append only!) */
    bool     remote_enabled;
    uint16_t remote_interval_s;

    /* pairing with a second sensor (since v1.3, append only!) */
    uint8_t  partner_mac[6];   /* 00:00:.. = not paired */
    float    baseline_partner; /* noise floor of the partner link */

    /* language of texts the sensor sends (since v1.4, append only!) */
    char     lang[4];          /* "en" or "de" */
} ruview_config_t;

void      config_init(void);
void      config_get(ruview_config_t *out);
esp_err_t config_set(const ruview_config_t *in);   /* clamps + saves */
void      config_defaults(ruview_config_t *c);
bool      config_is_de(void);

/* pick the text in the configured language */
#define TR(en, de) (config_is_de() ? (de) : (en))
void      config_factory_reset(void);
