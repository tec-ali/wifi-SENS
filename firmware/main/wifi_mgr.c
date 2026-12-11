#include "wifi_mgr.h"
#include <string.h>
#include <stdio.h>
#include <stdlib.h>
#include "esp_wifi.h"
#include "esp_netif.h"
#include "esp_event.h"
#include "esp_log.h"
#include "esp_timer.h"
#include "esp_mac.h"
#include "lwip/ip4_addr.h"
#include "sdkconfig.h"
#include "config.h"
#include "csi.h"

#define TAG "wifi"
#define AP_FALLBACK_RETRIES 6

static esp_netif_t *s_sta, *s_ap;
static bool s_connected, s_ap_active, s_has_creds;
static int s_retry;
static uint32_t s_disconnects;
static volatile int s_last_reason;
static esp_timer_handle_t s_reconnect_timer;
static char s_hostname[32];
static char s_ap_ssid[33];

static void start_ap(void)
{
    if (s_ap_active) return;
    wifi_config_t ap = { 0 };
    strlcpy((char *)ap.ap.ssid, s_ap_ssid, sizeof(ap.ap.ssid));
    ap.ap.ssid_len = strlen(s_ap_ssid);
    strlcpy((char *)ap.ap.password, CONFIG_RUVIEW_AP_PASS, sizeof(ap.ap.password));
    ap.ap.channel = 1;
    ap.ap.max_connection = 3;
    ap.ap.authmode = strlen(CONFIG_RUVIEW_AP_PASS) >= 8 ? WIFI_AUTH_WPA2_PSK : WIFI_AUTH_OPEN;
    esp_wifi_set_mode(s_has_creds ? WIFI_MODE_APSTA : WIFI_MODE_AP);
    esp_wifi_set_config(WIFI_IF_AP, &ap);
    s_ap_active = true;
    ESP_LOGW(TAG, "Setup hotspot active: %s (password: %s) -> http://192.168.4.1",
             s_ap_ssid, CONFIG_RUVIEW_AP_PASS);
}

static void stop_ap(void)
{
    if (!s_ap_active || !s_has_creds) return;
    esp_wifi_set_mode(WIFI_MODE_STA);
    s_ap_active = false;
    ESP_LOGI(TAG, "Setup hotspot stopped");
}

static void reconnect_cb(void *arg) { esp_wifi_connect(); }

static void on_event(void *arg, esp_event_base_t base, int32_t id, void *data)
{
    if (base == WIFI_EVENT && id == WIFI_EVENT_STA_START) {
        if (s_has_creds) esp_wifi_connect();
    } else if (base == WIFI_EVENT && id == WIFI_EVENT_STA_DISCONNECTED) {
        wifi_event_sta_disconnected_t *d = data;
        s_last_reason = d->reason;
        if (!s_has_creds) return;
        if (s_connected) s_disconnects++;
        s_connected = false;
        csi_stop();
        s_retry++;
        ESP_LOGW(TAG, "WiFi disconnected (reason %d), attempt %d", d->reason, s_retry);
        if (s_retry >= AP_FALLBACK_RETRIES) start_ap();
        int delay_ms = s_retry < 5 ? 1000 : 5000;
        esp_timer_stop(s_reconnect_timer);
        esp_timer_start_once(s_reconnect_timer, delay_ms * 1000LL);
    } else if (base == IP_EVENT && id == IP_EVENT_STA_GOT_IP) {
        ip_event_got_ip_t *e = data;
        ESP_LOGI(TAG, "Connected, IP " IPSTR, IP2STR(&e->ip_info.ip));
        s_connected = true;
        s_retry = 0;
        stop_ap();
        ruview_config_t cfg;
        config_get(&cfg);
        wifi_mgr_apply_tx_power(cfg.tx_power_dbm);
        csi_start(e->ip_info.gw.addr);
    }
}

void wifi_mgr_apply_tx_power(int8_t dbm)
{
    esp_err_t err = esp_wifi_set_max_tx_power(dbm * 4);
    if (err != ESP_OK) ESP_LOGW(TAG, "TX power: %s", esp_err_to_name(err));
}

void wifi_mgr_start(void)
{
    ESP_ERROR_CHECK(esp_netif_init());
    ESP_ERROR_CHECK(esp_event_loop_create_default());
    s_sta = esp_netif_create_default_wifi_sta();
    s_ap  = esp_netif_create_default_wifi_ap();

    uint8_t mac[6];
    esp_read_mac(mac, ESP_MAC_WIFI_STA);
    snprintf(s_hostname, sizeof(s_hostname), "ruview-%02x%02x", mac[4], mac[5]);
    snprintf(s_ap_ssid, sizeof(s_ap_ssid), "RuView-Setup-%02X%02X", mac[4], mac[5]);
    esp_netif_set_hostname(s_sta, s_hostname);

    wifi_init_config_t init = WIFI_INIT_CONFIG_DEFAULT();
    ESP_ERROR_CHECK(esp_wifi_init(&init));
    ESP_ERROR_CHECK(esp_wifi_set_storage(WIFI_STORAGE_RAM));
    ESP_ERROR_CHECK(esp_event_handler_register(WIFI_EVENT, ESP_EVENT_ANY_ID, on_event, NULL));
    ESP_ERROR_CHECK(esp_event_handler_register(IP_EVENT, IP_EVENT_STA_GOT_IP, on_event, NULL));

    const esp_timer_create_args_t targs = { .callback = reconnect_cb, .name = "wifi_rc" };
    ESP_ERROR_CHECK(esp_timer_create(&targs, &s_reconnect_timer));

    ruview_config_t cfg;
    config_get(&cfg);
    s_has_creds = cfg.wifi_ssid[0] != 0;

    if (s_has_creds) {
        wifi_config_t sta = { 0 };
        strlcpy((char *)sta.sta.ssid, cfg.wifi_ssid, sizeof(sta.sta.ssid));
        strlcpy((char *)sta.sta.password, cfg.wifi_pass, sizeof(sta.sta.password));
        sta.sta.threshold.authmode = cfg.wifi_pass[0] ? WIFI_AUTH_WPA_PSK : WIFI_AUTH_OPEN;
        sta.sta.pmf_cfg.capable = true;
        ESP_ERROR_CHECK(esp_wifi_set_mode(WIFI_MODE_STA));
        ESP_ERROR_CHECK(esp_wifi_set_config(WIFI_IF_STA, &sta));
        /* 802.11b/g/n gives more uniform CSI data than 802.11ax */
        esp_wifi_set_protocol(WIFI_IF_STA, WIFI_PROTOCOL_11B | WIFI_PROTOCOL_11G | WIFI_PROTOCOL_11N);
    } else {
        start_ap();
    }
    ESP_ERROR_CHECK(esp_wifi_start());
    /* No power save: otherwise CSI packets are missed */
    esp_wifi_set_ps(WIFI_PS_NONE);
    if (s_has_creds) esp_wifi_set_bandwidth(WIFI_IF_STA, WIFI_BW_HT20);
    wifi_mgr_apply_tx_power(cfg.tx_power_dbm);
}

bool wifi_mgr_connected(void) { return s_connected; }

static void ip_to_str(uint32_t addr, char *out, size_t len)
{
    esp_ip4_addr_t a = { .addr = addr };
    snprintf(out, len, IPSTR, IP2STR(&a));
}

void wifi_mgr_get_info(wifi_info_t *o)
{
    memset(o, 0, sizeof(*o));
    o->sta_connected = s_connected;
    o->ap_active = s_ap_active;
    o->disconnects = s_disconnects;
    strlcpy(o->mode, s_ap_active ? (s_has_creds ? "apsta" : "ap") : "sta", sizeof(o->mode));
    strlcpy(o->hostname, s_hostname, sizeof(o->hostname));
    strlcpy(o->ap_ssid, s_ap_active ? s_ap_ssid : "", sizeof(o->ap_ssid));

    uint8_t mac[6];
    esp_read_mac(mac, ESP_MAC_WIFI_STA);
    snprintf(o->mac, sizeof(o->mac), MACSTR, MAC2STR(mac));

    if (s_ap_active) {
        esp_netif_ip_info_t ip;
        if (esp_netif_get_ip_info(s_ap, &ip) == ESP_OK) ip_to_str(ip.ip.addr, o->ap_ip, sizeof(o->ap_ip));
    }
    if (!s_connected) return;

    wifi_ap_record_t ap;
    if (esp_wifi_sta_get_ap_info(&ap) == ESP_OK) {
        strlcpy(o->ssid, (const char *)ap.ssid, sizeof(o->ssid));
        snprintf(o->bssid, sizeof(o->bssid), MACSTR, MAC2STR(ap.bssid));
        o->channel = ap.primary;
        o->rssi = ap.rssi;
    }
    esp_netif_ip_info_t ip;
    if (esp_netif_get_ip_info(s_sta, &ip) == ESP_OK) {
        ip_to_str(ip.ip.addr, o->ip, sizeof(o->ip));
        ip_to_str(ip.netmask.addr, o->netmask, sizeof(o->netmask));
        ip_to_str(ip.gw.addr, o->gateway, sizeof(o->gateway));
    }
    esp_netif_dns_info_t dns;
    if (esp_netif_get_dns_info(s_sta, ESP_NETIF_DNS_MAIN, &dns) == ESP_OK) {
        ip_to_str(dns.ip.u_addr.ip4.addr, o->dns, sizeof(o->dns));
    }
}

esp_err_t wifi_mgr_set_credentials(const char *ssid, const char *pass)
{
    ruview_config_t cfg;
    config_get(&cfg);
    strlcpy(cfg.wifi_ssid, ssid ? ssid : "", sizeof(cfg.wifi_ssid));
    strlcpy(cfg.wifi_pass, pass ? pass : "", sizeof(cfg.wifi_pass));
    return config_set(&cfg);
}

int wifi_mgr_scan(wifi_scan_entry_t *out, int max)
{
    wifi_mode_t mode;
    esp_wifi_get_mode(&mode);
    if (mode == WIFI_MODE_AP) esp_wifi_set_mode(WIFI_MODE_APSTA);
    wifi_scan_config_t sc = { .show_hidden = false };
    if (esp_wifi_scan_start(&sc, true) != ESP_OK) return 0;
    uint16_t n = max;
    wifi_ap_record_t *recs = calloc(max, sizeof(wifi_ap_record_t));
    if (!recs) { esp_wifi_clear_ap_list(); return 0; }
    esp_wifi_scan_get_ap_records(&n, recs);
    for (int i = 0; i < n; i++) {
        strlcpy(out[i].ssid, (const char *)recs[i].ssid, sizeof(out[i].ssid));
        out[i].rssi = recs[i].rssi;
        out[i].channel = recs[i].primary;
        out[i].secure = recs[i].authmode != WIFI_AUTH_OPEN;
    }
    free(recs);
    return n;
}

int wifi_mgr_last_reason(void) { return s_last_reason; }

esp_err_t wifi_mgr_connect(const char *ssid, const char *pass)
{
    esp_err_t err = wifi_mgr_set_credentials(ssid, pass);
    if (err != ESP_OK) return err;
    s_has_creds = true;
    s_retry = 0;
    s_last_reason = 0;

    wifi_config_t sta = { 0 };
    strlcpy((char *)sta.sta.ssid, ssid, sizeof(sta.sta.ssid));
    strlcpy((char *)sta.sta.password, pass ? pass : "", sizeof(sta.sta.password));
    sta.sta.threshold.authmode = (pass && pass[0]) ? WIFI_AUTH_WPA_PSK : WIFI_AUTH_OPEN;
    sta.sta.pmf_cfg.capable = true;

    bool was_connected = s_connected;
    if (was_connected) esp_wifi_disconnect();   /* the event handler reconnects afterwards */
    wifi_mode_t mode;
    esp_wifi_get_mode(&mode);
    if (mode == WIFI_MODE_AP) esp_wifi_set_mode(WIFI_MODE_APSTA);
    esp_wifi_set_config(WIFI_IF_STA, &sta);
    esp_wifi_set_protocol(WIFI_IF_STA, WIFI_PROTOCOL_11B | WIFI_PROTOCOL_11G | WIFI_PROTOCOL_11N);
    esp_wifi_set_bandwidth(WIFI_IF_STA, WIFI_BW_HT20);
    if (!was_connected) esp_wifi_connect();
    ESP_LOGI(TAG, "Connecting to new WiFi '%s'", ssid);
    return ESP_OK;
}
