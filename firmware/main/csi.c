#include "csi.h"
#include <string.h>
#include "freertos/FreeRTOS.h"
#include "freertos/semphr.h"
#include "esp_wifi.h"
#include "esp_log.h"
#include "esp_timer.h"
#include "ping/ping_sock.h"
#include "lwip/ip_addr.h"
#include "config.h"
#include "dsp.h"
#include "partner.h"

#define TAG "csi"

static esp_ping_handle_t s_ping;
static uint8_t s_bssid[6];
static uint8_t s_partner[6];
static volatile bool s_partner_on;
static uint32_t s_gw;
static volatile bool s_running;
static uint32_t s_ok, s_timeout;
static SemaphoreHandle_t s_mtx;

static void lock(void)
{
    if (!s_mtx) s_mtx = xSemaphoreCreateRecursiveMutex();
    xSemaphoreTakeRecursive(s_mtx, portMAX_DELAY);
}
static void unlock(void) { xSemaphoreGiveRecursive(s_mtx); }

static uint8_t isqrt16(uint32_t v)
{
    uint32_t r = 0, bit = 1u << 14;
    while (bit > v) bit >>= 2;
    while (bit) {
        if (v >= r + bit) { v -= r + bit; r = (r >> 1) + bit; }
        else r >>= 1;
        bit >>= 2;
    }
    return r > 255 ? 255 : (uint8_t)r;
}

static void csi_cb(void *ctx, wifi_csi_info_t *info)
{
    if (!s_running || !info || !info->buf || info->len < 8) return;
    uint8_t link;
    if (memcmp(info->mac, s_bssid, 6) == 0) link = 0;                       /* Router     */
    else if (s_partner_on && memcmp(info->mac, s_partner, 6) == 0) link = 1; /* Partner-ESP */
    else return;

    csi_sample_t s;
    s.link = link;
    s.ts_us = esp_timer_get_time();
    s.len = info->len;
    s.rssi = info->rx_ctrl.rssi;
    int pairs = info->len / 2;
    if (pairs > RUVIEW_MAX_SC) pairs = RUVIEW_MAX_SC;
    s.n = pairs;
    const int8_t *b = info->buf;
    for (int i = 0; i < pairs; i++) {
        int im = b[2 * i], re = b[2 * i + 1];
        s.amp[i] = isqrt16((uint32_t)(re * re + im * im));
    }
    if (info->first_word_invalid) { s.amp[0] = 0; s.amp[1] = 0; }
    dsp_push_sample(&s);
}

static void on_ping_ok(esp_ping_handle_t h, void *arg)
{
    uint32_t gap = 0;
    esp_ping_get_profile(h, ESP_PING_PROF_TIMEGAP, &gap, sizeof(gap));
    s_ok++;
    ruview_state_t *st = state_lock();
    st->gw_rtt_ms = st->gw_rtt_ms < 0 ? gap : st->gw_rtt_ms * 0.95f + gap * 0.05f;
    if ((s_ok + s_timeout) >= 200) {
        st->gw_loss_pct = 100.0f * s_timeout / (s_ok + s_timeout);
        s_ok = s_timeout = 0;
    }
    state_unlock();
}

static void on_ping_timeout(esp_ping_handle_t h, void *arg) { s_timeout++; }

static void start_ping(uint16_t hz)
{
    esp_ping_config_t pc = ESP_PING_DEFAULT_CONFIG();
    ip_addr_t target = { 0 };
    target.type = IPADDR_TYPE_V4;
    ip_2_ip4(&target)->addr = s_gw;
    pc.target_addr = target;
    pc.count = ESP_PING_COUNT_INFINITE;
    pc.interval_ms = 1000 / (hz ? hz : 50);
    pc.timeout_ms = 500;
    pc.data_size = 4;
    pc.task_stack_size = 3072;
    pc.task_prio = 3;

    esp_ping_callbacks_t cbs = {
        .on_ping_success = on_ping_ok,
        .on_ping_timeout = on_ping_timeout,
    };
    if (esp_ping_new_session(&pc, &cbs, &s_ping) == ESP_OK) {
        esp_ping_start(s_ping);
    } else {
        ESP_LOGE(TAG, "Ping-Session konnte nicht erstellt werden");
        s_ping = NULL;
    }
}

static void stop_ping(void)
{
    if (s_ping) {
        esp_ping_stop(s_ping);
        esp_ping_delete_session(s_ping);
        s_ping = NULL;
    }
}

void csi_start(uint32_t gw_addr)
{
    lock();
    if (s_running) csi_stop();
    wifi_ap_record_t ap;
    if (esp_wifi_sta_get_ap_info(&ap) != ESP_OK) {
        ESP_LOGE(TAG, "Keine AP-Info, CSI nicht gestartet");
        unlock();
        return;
    }
    memcpy(s_bssid, ap.bssid, 6);
    s_gw = gw_addr;

#if CONFIG_SOC_WIFI_HE_SUPPORT
    wifi_csi_config_t csi = {
        .enable = 1,
        .acquire_csi_legacy = 1,
        .acquire_csi_ht20 = 1,
        .acquire_csi_ht40 = 0,
        .acquire_csi_su = 0,
        .acquire_csi_mu = 0,
        .acquire_csi_dcm = 0,
        .acquire_csi_beamformed = 0,
        .acquire_csi_he_stbc = 0,
        .val_scale_cfg = 0,
        .dump_ack_en = 0,
    };
#else
    wifi_csi_config_t csi = {
        .lltf_en = true,
        .htltf_en = false,
        .stbc_htltf2_en = false,
        .ltf_merge_en = true,
        .channel_filter_en = true,
        .manu_scale = false,
    };
#endif
    ESP_ERROR_CHECK_WITHOUT_ABORT(esp_wifi_set_csi_config(&csi));
    ESP_ERROR_CHECK_WITHOUT_ABORT(esp_wifi_set_csi_rx_cb(csi_cb, NULL));
    ESP_ERROR_CHECK_WITHOUT_ABORT(esp_wifi_set_csi(true));

    ruview_config_t cfg;
    config_get(&cfg);
    s_running = true;
    start_ping(cfg.sample_rate_hz);
    partner_start();
    ESP_LOGI(TAG, "CSI aktiv, %d Hz", cfg.sample_rate_hz);
    unlock();
}

void csi_stop(void)
{
    lock();
    if (s_running) {
        s_running = false;
        partner_stop();
        stop_ping();
        esp_wifi_set_csi(false);
    }
    unlock();
}

void csi_set_rate(uint16_t hz)
{
    lock();
    if (s_running) {
        stop_ping();
        start_ping(hz);
    }
    unlock();
}

bool csi_running(void) { return s_running; }

void csi_set_partner(const uint8_t *mac)
{
    static const uint8_t zero[6] = { 0 };
    if (mac && memcmp(mac, zero, 6) != 0) {
        memcpy(s_partner, mac, 6);
        s_partner_on = true;
    } else {
        s_partner_on = false;
    }
}
