#pragma once
#include <stdbool.h>
#include <stdint.h>
#include "esp_err.h"

#define RUVIEW_FW_VERSION "1.3.0"

typedef struct {
    char     device_name[32];
    char     wifi_ssid[33];
    char     wifi_pass[65];

    /* Erfassung */
    float    range_m;          /* gewuenschte Reichweite 0.5 .. 10 m   */
    uint8_t  sensitivity;      /* 1 .. 100                              */
    uint16_t sample_rate_hz;   /* CSI-Abtastrate 10 .. 100 Hz           */
    int8_t   tx_power_dbm;     /* 2 .. 20 dBm                           */
    uint16_t motion_hold_s;    /* Bewegung bleibt so lange "aktiv"      */
    bool     vitals_enabled;   /* Atem/Herz berechnen                   */
    float    baseline;         /* kalibriertes Grundrauschen, 0 = auto  */

    /* Geraet */
    bool     led_enabled;
    uint8_t  led_brightness;   /* 1 .. 100 %                            */

    /* Benachrichtigungen (ntfy) */
    char     ntfy_server[64];
    char     ntfy_topic[64];
    uint16_t notify_cooldown_s;

    /* Strom */
    bool     ina219_enabled;
    uint8_t  ina219_sda;
    uint8_t  ina219_scl;
    float    ina219_shunt_ohm;
    float    supply_voltage;   /* fuer die Schaetzung ohne Sensor       */

    /* Fernzugriff: Status an <ntfy_topic>-status (ab v1.2, nur anhaengen!) */
    bool     remote_enabled;
    uint16_t remote_interval_s;

    /* Kopplung mit einem zweiten Sensor (ab v1.3, nur anhaengen!) */
    uint8_t  partner_mac[6];   /* 00:00:.. = nicht gekoppelt */
    float    baseline_partner; /* Grundrauschen der Partner-Strecke */
} ruview_config_t;

void      config_init(void);
void      config_get(ruview_config_t *out);
esp_err_t config_set(const ruview_config_t *in);   /* klemmt + speichert */
void      config_defaults(ruview_config_t *c);
void      config_factory_reset(void);
