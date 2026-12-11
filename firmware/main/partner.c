#include "partner.h"
#include <string.h>
#include "freertos/FreeRTOS.h"
#include "freertos/task.h"
#include "esp_now.h"
#include "esp_wifi.h"
#include "esp_log.h"
#include "esp_timer.h"
#include "config.h"
#include "state.h"
#include "csi.h"
#include "wifi_mgr.h"

#define TAG "partner"
#define PKT_MAGIC 0x52565031u   /* "RVP1" */

typedef struct __attribute__((packed)) {
    uint32_t magic;
    uint16_t seq;
    uint8_t  level;
    uint8_t  flags;     /* bit0 Bewegung, bit1 Anwesenheit */
    char     name[24];
} rv_pkt_t;

static bool s_init;
static volatile bool s_run;
static TaskHandle_t s_task;
static uint8_t s_peer[6];

static bool mac_valid(const uint8_t *m)
{
    static const uint8_t zero[6] = { 0 };
    return memcmp(m, zero, 6) != 0;
}

static void on_recv(const esp_now_recv_info_t *info, const uint8_t *data, int len)
{
    if (!info || len < (int)sizeof(rv_pkt_t) - 24) return;
    if (memcmp(info->src_addr, s_peer, 6) != 0) return;
    rv_pkt_t p = { 0 };
    memcpy(&p, data, len < (int)sizeof(p) ? len : (int)sizeof(p));
    if (p.magic != PKT_MAGIC) return;
    p.name[sizeof(p.name) - 1] = 0;
    ruview_state_t *st = state_lock();
    st->partner_seen_us = esp_timer_get_time();
    st->partner_rssi = info->rx_ctrl ? info->rx_ctrl->rssi : 0;
    st->partner_their_level = p.level;
    st->partner_their_motion = p.flags & 1;
    st->partner_their_presence = (p.flags >> 1) & 1;
    strlcpy(st->partner_name, p.name, sizeof(st->partner_name));
    state_unlock();
}

static void send_task(void *arg)
{
    uint16_t seq = 0;
    rv_pkt_t p = { .magic = PKT_MAGIC };
    while (s_run) {
        ruview_config_t cfg;
        config_get(&cfg);
        ruview_state_t st;
        state_copy(&st);
        p.seq = seq++;
        p.level = (uint8_t)(st.link_level[0] > 100 ? 100 : st.link_level[0]);
        p.flags = (st.link_motion[0] ? 1 : 0) | (st.presence ? 2 : 0);
        strlcpy(p.name, cfg.device_name, sizeof(p.name));
        esp_now_send(s_peer, (const uint8_t *)&p, sizeof(p));

        bool seen = (esp_timer_get_time() - st.partner_seen_us) < 5000000LL && st.partner_seen_us > 0;
        ruview_state_t *w = state_lock();
        w->partner_seen = seen;
        state_unlock();

        vTaskDelay(pdMS_TO_TICKS(40));   /* ~25 Pakete/s */
    }
    s_task = NULL;
    vTaskDelete(NULL);
}

void partner_start(void)
{
    ruview_config_t cfg;
    config_get(&cfg);
    ruview_state_t *st = state_lock();
    st->partner_configured = mac_valid(cfg.partner_mac);
    st->partner_seen = false;
    state_unlock();

    if (!mac_valid(cfg.partner_mac) || !wifi_mgr_connected()) {
        csi_set_partner(NULL);
        return;
    }
    if (!s_init) {
        if (esp_now_init() != ESP_OK) { ESP_LOGE(TAG, "ESP-NOW-Init fehlgeschlagen"); return; }
        esp_now_register_recv_cb(on_recv);
        s_init = true;
    }
    if (esp_now_is_peer_exist(s_peer)) esp_now_del_peer(s_peer);
    memcpy(s_peer, cfg.partner_mac, 6);
    esp_now_peer_info_t pi = { 0 };
    memcpy(pi.peer_addr, s_peer, 6);
    pi.channel = 0;                 /* aktueller Kanal (= Router-Kanal) */
    pi.ifidx = WIFI_IF_STA;
    pi.encrypt = false;
    if (esp_now_add_peer(&pi) != ESP_OK) { ESP_LOGE(TAG, "Peer konnte nicht hinzugefuegt werden"); return; }
    /* OFDM-Rate, damit der Partner CSI (HT-LTF) messen kann */
    esp_now_rate_config_t rc = {
        .phymode = WIFI_PHY_MODE_HT20,
        .rate = WIFI_PHY_RATE_MCS0_LGI,
        .ersu = false,
        .dcm = false,
    };
    esp_err_t err = esp_now_set_peer_rate_config(s_peer, &rc);
    if (err != ESP_OK) ESP_LOGW(TAG, "Rate: %s", esp_err_to_name(err));

    csi_set_partner(s_peer);
    if (!s_task) {
        s_run = true;
        xTaskCreate(send_task, "partner", 3072, NULL, 3, &s_task);
    }
    ESP_LOGI(TAG, "Gekoppelt mit %02x:%02x:%02x:%02x:%02x:%02x",
             s_peer[0], s_peer[1], s_peer[2], s_peer[3], s_peer[4], s_peer[5]);
}

void partner_stop(void)
{
    s_run = false;
    for (int i = 0; i < 20 && s_task; i++) vTaskDelay(pdMS_TO_TICKS(10));
    csi_set_partner(NULL);
    if (s_init && esp_now_is_peer_exist(s_peer)) esp_now_del_peer(s_peer);
}

void partner_reconfigure(void)
{
    partner_stop();
    partner_start();
}
