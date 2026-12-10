#pragma once
#include <stdbool.h>
#include <stdint.h>
#include "esp_err.h"

typedef struct {
    bool     sta_connected;
    bool     ap_active;
    char     mode[8];          /* "sta", "ap", "apsta" */
    char     ssid[33];
    char     bssid[18];
    uint8_t  channel;
    int8_t   rssi;
    char     ip[16], netmask[16], gateway[16], dns[16];
    char     mac[18];
    char     hostname[32];
    char     ap_ssid[33];
    char     ap_ip[16];
    uint32_t disconnects;
} wifi_info_t;

typedef struct {
    char    ssid[33];
    int8_t  rssi;
    uint8_t channel;
    bool    secure;
} wifi_scan_entry_t;

void wifi_mgr_start(void);
int  wifi_mgr_scan(wifi_scan_entry_t *out, int max);
void wifi_mgr_get_info(wifi_info_t *out);
void wifi_mgr_apply_tx_power(int8_t dbm);
bool wifi_mgr_connected(void);
/* Speichert Zugangsdaten und verbindet sofort (ohne Neustart). */
esp_err_t wifi_mgr_connect(const char *ssid, const char *pass);
/* letzter Trennungsgrund (wifi_err_reason_t), 0 = keiner */
int wifi_mgr_last_reason(void);
/* Speichert neue Zugangsdaten (wirksam nach Neustart). */
esp_err_t wifi_mgr_set_credentials(const char *ssid, const char *pass);
