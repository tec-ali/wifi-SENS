#include "ble_prov.h"
#include <string.h>
#include <stdio.h>
#include "freertos/FreeRTOS.h"
#include "freertos/task.h"
#include "freertos/queue.h"
#include "esp_log.h"
#include "esp_timer.h"
#include "esp_mac.h"
#include "esp_wifi.h"
#include "nimble/nimble_port.h"
#include "nimble/nimble_port_freertos.h"
#include "host/ble_hs.h"
#include "host/util/util.h"
#include "services/gap/ble_svc_gap.h"
#include "services/gatt/ble_svc_gatt.h"
#include "cJSON.h"
#include "config.h"
#include "wifi_mgr.h"

#define TAG "ble"
#define ACTIVE_AFTER_BOOT_US (300LL * 1000000LL)

enum { CHR_CTRL = 1, CHR_STATUS, CHR_NETWORKS };
typedef enum { P_IDLE, P_SCANNING, P_SCANNED, P_CONNECTING, P_CONNECTED, P_FAILED } pstate_t;
static const char *PSTATE_STR[] = { "idle", "scanning", "scanned", "connecting", "connected", "failed" };

typedef struct {
    char cmd[12];
    char ssid[33];
    char pass[65];
} pcmd_t;

/* 7a3e000X-5e1b-4c5a-9f2d-52557669657e (little endian) */
#define RUVIEW_UUID(x) BLE_UUID128_INIT(0x7e, 0x65, 0x69, 0x76, 0x55, 0x52, 0x2d, 0x9f, \
                                        0x5a, 0x4c, 0x1b, 0x5e, (x), 0x00, 0x3e, 0x7a)
static const ble_uuid128_t UUID_SVC = RUVIEW_UUID(0x01);
static const ble_uuid128_t UUID_CTRL = RUVIEW_UUID(0x02);
static const ble_uuid128_t UUID_STATUS = RUVIEW_UUID(0x03);
static const ble_uuid128_t UUID_NETS = RUVIEW_UUID(0x04);

static QueueHandle_t s_cmdq;
static volatile pstate_t s_pstate = P_IDLE;
static char s_msg[64];
static char s_ssid[33];
static char s_nets[600] = "[]";
static char s_buf[640];
static char s_wbuf[256];
static char s_tmp[600];
static uint16_t s_status_handle;
static volatile uint16_t s_conn = BLE_HS_CONN_HANDLE_NONE;
static volatile bool s_running;
static uint8_t s_addr_type;
static char s_name[24];

static void advertise(void);

static void build_status(char *out, size_t len)
{
    wifi_info_t w;
    wifi_mgr_get_info(&w);
    ruview_config_t cfg;
    config_get(&cfg);
    cJSON *j = cJSON_CreateObject();
    cJSON_AddStringToObject(j, "state", PSTATE_STR[s_pstate]);
    cJSON_AddStringToObject(j, "ip", w.sta_connected ? w.ip : "");
    cJSON_AddStringToObject(j, "ssid", w.sta_connected ? w.ssid : s_ssid);
    cJSON_AddStringToObject(j, "msg", s_msg);
    cJSON_AddStringToObject(j, "name", cfg.device_name);
    cJSON_AddStringToObject(j, "fw", RUVIEW_FW_VERSION);
    if (!cJSON_PrintPreallocated(j, out, len, false)) strlcpy(out, "{}", len);
    cJSON_Delete(j);
}

static void set_state(pstate_t st, const char *msg)
{
    s_pstate = st;
    strlcpy(s_msg, msg ? msg : "", sizeof(s_msg));
    if (s_running && s_status_handle) ble_gatts_chr_updated(s_status_handle);
}

static int chr_access(uint16_t conn, uint16_t attr, struct ble_gatt_access_ctxt *ctxt, void *arg)
{
    int which = (int)(intptr_t)arg;
    if (ctxt->op == BLE_GATT_ACCESS_OP_READ_CHR) {
        if (which == CHR_STATUS) build_status(s_buf, sizeof(s_buf));
        else strlcpy(s_buf, s_nets, sizeof(s_buf));
        return os_mbuf_append(ctxt->om, s_buf, strlen(s_buf)) == 0 ? 0 : BLE_ATT_ERR_INSUFFICIENT_RES;
    }
    if (ctxt->op == BLE_GATT_ACCESS_OP_WRITE_CHR && which == CHR_CTRL) {
        uint16_t len = 0;
        if (ble_hs_mbuf_to_flat(ctxt->om, s_wbuf, sizeof(s_wbuf) - 1, &len) != 0)
            return BLE_ATT_ERR_INVALID_ATTR_VALUE_LEN;
        s_wbuf[len] = 0;
        cJSON *j = cJSON_Parse(s_wbuf);
        if (!j) return BLE_ATT_ERR_UNLIKELY;
        pcmd_t c = { 0 };
        cJSON *it;
        if (cJSON_IsString(it = cJSON_GetObjectItem(j, "cmd"))) strlcpy(c.cmd, it->valuestring, sizeof(c.cmd));
        if (cJSON_IsString(it = cJSON_GetObjectItem(j, "ssid"))) strlcpy(c.ssid, it->valuestring, sizeof(c.ssid));
        if (cJSON_IsString(it = cJSON_GetObjectItem(j, "pass"))) strlcpy(c.pass, it->valuestring, sizeof(c.pass));
        if (cJSON_IsString(it = cJSON_GetObjectItem(j, "lang"))) {   /* app language for status texts */
            ruview_config_t cfg;
            config_get(&cfg);
            if (strncmp(cfg.lang, it->valuestring, sizeof(cfg.lang)) != 0) {
                strlcpy(cfg.lang, it->valuestring, sizeof(cfg.lang));
                config_set(&cfg);
            }
        }
        cJSON_Delete(j);
        xQueueSend(s_cmdq, &c, 0);
        return 0;
    }
    return BLE_ATT_ERR_UNLIKELY;
}

static const struct ble_gatt_svc_def SVCS[] = {
    {
        .type = BLE_GATT_SVC_TYPE_PRIMARY,
        .uuid = &UUID_SVC.u,
        .characteristics = (struct ble_gatt_chr_def[]) {
            { .uuid = &UUID_CTRL.u, .access_cb = chr_access, .arg = (void *)CHR_CTRL,
              .flags = BLE_GATT_CHR_F_WRITE },
            { .uuid = &UUID_STATUS.u, .access_cb = chr_access, .arg = (void *)CHR_STATUS,
              .flags = BLE_GATT_CHR_F_READ | BLE_GATT_CHR_F_NOTIFY, .val_handle = &s_status_handle },
            { .uuid = &UUID_NETS.u, .access_cb = chr_access, .arg = (void *)CHR_NETWORKS,
              .flags = BLE_GATT_CHR_F_READ },
            { 0 },
        },
    },
    { 0 },
};

static int gap_event(struct ble_gap_event *ev, void *arg)
{
    switch (ev->type) {
    case BLE_GAP_EVENT_CONNECT:
        if (ev->connect.status == 0) {
            s_conn = ev->connect.conn_handle;
            ESP_LOGI(TAG, "App connected");
        } else if (s_running) {
            advertise();
        }
        break;
    case BLE_GAP_EVENT_DISCONNECT:
        s_conn = BLE_HS_CONN_HANDLE_NONE;
        if (s_running) advertise();
        break;
    case BLE_GAP_EVENT_ADV_COMPLETE:
        if (s_running) advertise();
        break;
    default:
        break;
    }
    return 0;
}

static void advertise(void)
{
    struct ble_hs_adv_fields f = { 0 };
    f.flags = BLE_HS_ADV_F_DISC_GEN | BLE_HS_ADV_F_BREDR_UNSUP;
    f.uuids128 = &UUID_SVC;
    f.num_uuids128 = 1;
    f.uuids128_is_complete = 1;
    if (ble_gap_adv_set_fields(&f) != 0) return;

    struct ble_hs_adv_fields r = { 0 };
    r.name = (uint8_t *)s_name;
    r.name_len = strlen(s_name);
    r.name_is_complete = 1;
    ble_gap_adv_rsp_set_fields(&r);

    struct ble_gap_adv_params p = { 0 };
    p.conn_mode = BLE_GAP_CONN_MODE_UND;
    p.disc_mode = BLE_GAP_DISC_MODE_GEN;
    ble_gap_adv_start(s_addr_type, NULL, BLE_HS_FOREVER, &p, gap_event, NULL);
}

static void on_sync(void)
{
    ble_hs_util_ensure_addr(0);
    ble_hs_id_infer_auto(0, &s_addr_type);
    advertise();
    ESP_LOGI(TAG, "Bluetooth provisioning active as '%s'", s_name);
}

static void on_reset(int reason) { ESP_LOGW(TAG, "BLE reset %d", reason); }

static void host_task(void *arg)
{
    nimble_port_run();
    nimble_port_freertos_deinit();
}

static void ble_stop(void)
{
    if (!s_running) return;
    s_running = false;
    ble_gap_adv_stop();
    if (nimble_port_stop() == 0) nimble_port_deinit();
    ESP_LOGI(TAG, "Bluetooth provisioning stopped");
}

static void do_scan(void)
{
    set_state(P_SCANNING, TR("Scanning WiFi networks", "Suche WLAN-Netze"));
    wifi_scan_entry_t *list = calloc(20, sizeof(wifi_scan_entry_t));
    if (!list) { set_state(P_FAILED, TR("Out of memory", "Kein Speicher")); return; }
    int n = wifi_mgr_scan(list, 20);
    cJSON *arr = cJSON_CreateArray();
    int added = 0;
    for (int i = 0; i < n && added < 12; i++) {
        if (!list[i].ssid[0]) continue;
        bool dup = false;
        for (int k = 0; k < i; k++) if (!strcmp(list[k].ssid, list[i].ssid)) dup = true;
        if (dup) continue;
        cJSON *e = cJSON_CreateObject();
        cJSON_AddStringToObject(e, "s", list[i].ssid);
        cJSON_AddNumberToObject(e, "r", list[i].rssi);
        cJSON_AddNumberToObject(e, "e", list[i].secure ? 1 : 0);
        cJSON_AddItemToArray(arr, e);
        added++;
        if (cJSON_PrintPreallocated(arr, s_tmp, sizeof(s_tmp) - 8, false) == 0) {
            cJSON_DeleteItemFromArray(arr, cJSON_GetArraySize(arr) - 1);   /* too long */
            break;
        }
    }
    free(list);
    if (!cJSON_PrintPreallocated(arr, s_nets, sizeof(s_nets), false)) strlcpy(s_nets, "[]", sizeof(s_nets));
    cJSON_Delete(arr);
    set_state(P_SCANNED, "");
}

static void do_connect(const pcmd_t *c)
{
    if (!c->ssid[0]) { set_state(P_FAILED, TR("SSID missing", "SSID fehlt")); return; }
    strlcpy(s_ssid, c->ssid, sizeof(s_ssid));
    char m[64];
    snprintf(m, sizeof(m), TR("Connecting to %s", "Verbinde mit %s"), c->ssid);
    set_state(P_CONNECTING, m);
    wifi_mgr_connect(c->ssid, c->pass);

    int64_t t0 = esp_timer_get_time();
    vTaskDelay(pdMS_TO_TICKS(1500));
    for (;;) {
        if (wifi_mgr_connected()) {
            wifi_info_t w;
            wifi_mgr_get_info(&w);
            if (w.ip[0] && strcmp(w.ip, "0.0.0.0")) {
                set_state(P_CONNECTED, "Verbunden");
                return;
            }
        }
        int64_t el = esp_timer_get_time() - t0;
        int r = wifi_mgr_last_reason();
        bool auth = r == WIFI_REASON_AUTH_FAIL || r == WIFI_REASON_4WAY_HANDSHAKE_TIMEOUT ||
                    r == WIFI_REASON_HANDSHAKE_TIMEOUT || r == WIFI_REASON_MIC_FAILURE ||
                    r == WIFI_REASON_CONNECTION_FAIL;
        if (el > 12000000 && auth) { set_state(P_FAILED, TR("Wrong password?", "Falsches Passwort?")); return; }
        if (el > 12000000 && r == WIFI_REASON_NO_AP_FOUND) { set_state(P_FAILED, TR("Network not found (2.4 GHz only)", "Netz nicht gefunden (nur 2,4 GHz)")); return; }
        if (el > 30000000) { set_state(P_FAILED, TR("Timed out", "Zeitüberschreitung")); return; }
        vTaskDelay(pdMS_TO_TICKS(500));
    }
}

static void worker(void *arg)
{
    pcmd_t c;
    for (;;) {
        if (xQueueReceive(s_cmdq, &c, pdMS_TO_TICKS(5000)) == pdTRUE && s_running) {
            if (!strcmp(c.cmd, "scan")) do_scan();
            else if (!strcmp(c.cmd, "connect")) do_connect(&c);
        }
        if (!s_running) continue;
        bool idle = s_conn == BLE_HS_CONN_HANDLE_NONE && s_pstate != P_SCANNING && s_pstate != P_CONNECTING;
        bool done = esp_timer_get_time() > ACTIVE_AFTER_BOOT_US || s_pstate == P_CONNECTED;
        if (idle && done && wifi_mgr_connected()) ble_stop();
    }
}

void ble_prov_start(void)
{
    uint8_t mac[6];
    esp_read_mac(mac, ESP_MAC_WIFI_STA);
    snprintf(s_name, sizeof(s_name), "RuView-%02X%02X", mac[4], mac[5]);

    if (nimble_port_init() != ESP_OK) {
        ESP_LOGE(TAG, "NimBLE init failed");
        return;
    }
    ble_hs_cfg.sync_cb = on_sync;
    ble_hs_cfg.reset_cb = on_reset;
    ble_svc_gap_init();
    ble_svc_gatt_init();
    ble_svc_gap_device_name_set(s_name);
    if (ble_gatts_count_cfg(SVCS) != 0 || ble_gatts_add_svcs(SVCS) != 0) {
        ESP_LOGE(TAG, "Could not register GATT service");
        return;
    }
    s_cmdq = xQueueCreate(4, sizeof(pcmd_t));
    s_running = true;
    xTaskCreate(worker, "ble_prov", 4096, NULL, 3, NULL);
    nimble_port_freertos_init(host_task);
}
