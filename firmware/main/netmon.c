/* Internet check + push notifications via ntfy (https://ntfy.sh) */
#include "netmon.h"
#include <string.h>
#include <stdio.h>
#include <stdlib.h>
#include "freertos/FreeRTOS.h"
#include "freertos/queue.h"
#include "freertos/task.h"
#include "esp_http_client.h"
#include "esp_heap_caps.h"
#include "esp_crt_bundle.h"
#include "esp_timer.h"
#include "esp_log.h"
#include "config.h"
#include "state.h"
#include "wifi_mgr.h"
#include "cJSON.h"
#include "esp_timer.h"

#define TAG "netmon"

typedef enum { EV_MOTION, EV_TEST, EV_CLEAR, EV_STATUS } ev_type_t;
typedef struct { ev_type_t type; float level; } ev_t;

static QueueHandle_t s_q;
static int64_t s_last_push_us = -1000000000000LL;

void netmon_motion_event(float level)
{
    ev_t e = { EV_MOTION, level };
    if (s_q) xQueueSend(s_q, &e, 0);
}

void netmon_motion_clear(void)
{
    ev_t e = { EV_CLEAR, 0 };
    if (s_q) xQueueSend(s_q, &e, 0);
}

void netmon_status_now(void)
{
    ev_t e = { EV_STATUS, 0 };
    if (s_q) xQueueSend(s_q, &e, 0);
}

void netmon_test_notification(void)
{
    ev_t e = { EV_TEST, 0 };
    if (s_q) xQueueSend(s_q, &e, 0);
}

static void check_internet(void)
{
    esp_http_client_config_t c = {
        .url = "http://connectivitycheck.gstatic.com/generate_204",
        .timeout_ms = 4000,
    };
    esp_http_client_handle_t h = esp_http_client_init(&c);
    int64_t t0 = esp_timer_get_time();
    esp_err_t err = esp_http_client_perform(h);
    int status = esp_http_client_get_status_code(h);
    esp_http_client_cleanup(h);
    bool ok = err == ESP_OK && (status == 204 || status == 200);
    ruview_state_t *st = state_lock();
    st->internet_ok = ok;
    st->internet_ms = ok ? (int)((esp_timer_get_time() - t0) / 1000) : -1;
    state_unlock();
}

/* ntfy.sh allows ~250 messages per day per IP address. On HTTP 429 we pause
 * all status uploads for an hour so that real motion alerts still get through. */
#define NTFY_BACKOFF_US   (3600LL * 1000000LL)
#define EVENT_STATUS_GAP_US (600LL * 1000000LL)   /* motion/clear status at most every 10 min */
static int64_t s_backoff_until_us;

static void note_rate_limit(int status)
{
    if (status == 429) s_backoff_until_us = esp_timer_get_time() + NTFY_BACKOFF_US;
}

static bool send_ntfy(const ruview_config_t *cfg, const char *title, const char *msg, const char *tags)
{
    if (!cfg->ntfy_topic[0]) {
        ruview_state_t *st = state_lock();
        st->ntfy_ok = false;
        strlcpy(st->ntfy_err, "no topic set", sizeof(st->ntfy_err));
        state_unlock();
        return false;
    }
    char url[160];
    snprintf(url, sizeof(url), "%s/%s", cfg->ntfy_server, cfg->ntfy_topic);
    esp_http_client_config_t c = {
        .url = url,
        .method = HTTP_METHOD_POST,
        .timeout_ms = 8000,
        .crt_bundle_attach = esp_crt_bundle_attach,
    };
    size_t heap_before = heap_caps_get_free_size(MALLOC_CAP_8BIT);
    size_t block_before = heap_caps_get_largest_free_block(MALLOC_CAP_8BIT);
    esp_http_client_handle_t h = esp_http_client_init(&c);
    if (!h) return false;
    esp_http_client_set_header(h, "Title", title);
    esp_http_client_set_header(h, "Tags", tags);
    esp_http_client_set_header(h, "Priority", "high");
    esp_http_client_set_post_field(h, msg, strlen(msg));
    esp_err_t err = esp_http_client_perform(h);
    int status = esp_http_client_get_status_code(h);
    esp_http_client_cleanup(h);
    bool ok = err == ESP_OK && status >= 200 && status < 300;
    char why[64] = "";
    if (!ok) {
        if (err != ESP_OK) snprintf(why, sizeof(why), "%s (heap %u/%u KB)", esp_err_to_name(err),
                                    (unsigned)(heap_before / 1024), (unsigned)(block_before / 1024));
        else if (status == 429) snprintf(why, sizeof(why), "HTTP 429: ntfy.sh daily limit reached");
        else snprintf(why, sizeof(why), "HTTP %d", status);
        note_rate_limit(status);
        ESP_LOGW(TAG, "ntfy failed: %s", why);
    }
    ruview_state_t *st = state_lock();
    st->ntfy_ok = ok;
    strlcpy(st->ntfy_err, why, sizeof(st->ntfy_err));
    state_unlock();
    return ok;
}

/* Compact status for the app when away: POST <server>/<topic>-status */
static int64_t s_last_status_us = -1000000000000LL;

static void send_status(const ruview_config_t *cfg, const char *ev)
{
    if (!cfg->remote_enabled || !cfg->ntfy_topic[0]) return;
    if (esp_timer_get_time() < s_backoff_until_us) return;
    ruview_state_t st;
    state_copy(&st);
    wifi_info_t w;
    wifi_mgr_get_info(&w);

    cJSON *j = cJSON_CreateObject();
    cJSON_AddStringToObject(j, "ev", ev);
    cJSON_AddStringToObject(j, "h", w.hostname);
    cJSON_AddStringToObject(j, "n", cfg->device_name);
    cJSON_AddNumberToObject(j, "m", st.motion ? 1 : 0);
    cJSON_AddNumberToObject(j, "p", st.presence ? 1 : 0);
    cJSON_AddNumberToObject(j, "l", (int)st.motion_level);
    cJSON_AddNumberToObject(j, "e", st.motion_events);
    bool vok = st.vitals_state == VITALS_OK;
    cJSON_AddNumberToObject(j, "br", vok ? (int)(st.breath_bpm * 10) / 10.0 : 0);
    cJSON_AddNumberToObject(j, "bc", vok ? (int)(st.breath_conf * 100) / 100.0 : 0);
    cJSON_AddNumberToObject(j, "hr", vok ? (int)(st.heart_bpm * 10) / 10.0 : 0);
    cJSON_AddNumberToObject(j, "hc", vok ? (int)(st.heart_conf * 100) / 100.0 : 0);
    cJSON_AddNumberToObject(j, "mw", (int)st.power_mw);
    cJSON_AddNumberToObject(j, "mwh", (int)(st.energy_mwh * 10) / 10.0);
    cJSON_AddNumberToObject(j, "rssi", w.rssi);
    cJSON_AddNumberToObject(j, "up", (double)(esp_timer_get_time() / 1000000));
    cJSON_AddStringToObject(j, "ip", w.ip);
    char *body = cJSON_PrintUnformatted(j);
    cJSON_Delete(j);
    if (!body) return;

    char url[160];
    snprintf(url, sizeof(url), "%s/%s-status", cfg->ntfy_server, cfg->ntfy_topic);
    esp_http_client_config_t c = {
        .url = url,
        .method = HTTP_METHOD_POST,
        .timeout_ms = 8000,
        .crt_bundle_attach = esp_crt_bundle_attach,
    };
    esp_http_client_handle_t h = esp_http_client_init(&c);
    esp_http_client_set_header(h, "Priority", "min");
    esp_http_client_set_header(h, "Tags", "ruview");
    esp_http_client_set_post_field(h, body, strlen(body));
    esp_err_t err = esp_http_client_perform(h);
    int code = esp_http_client_get_status_code(h);
    esp_http_client_cleanup(h);
    free(body);
    note_rate_limit(code);
    if (err != ESP_OK || code < 200 || code >= 300) {
        ESP_LOGW(TAG, "Status upload failed: %s / %d", esp_err_to_name(err), code);
    }
    s_last_status_us = esp_timer_get_time();
}

static void netmon_task(void *arg)
{
    int64_t last_check = -100000000LL;
    for (;;) {
        ev_t e;
        bool got = xQueueReceive(s_q, &e, pdMS_TO_TICKS(1000)) == pdTRUE;
        if (!wifi_mgr_connected()) continue;
        int64_t now = esp_timer_get_time();
        ruview_config_t cfg;
        config_get(&cfg);

        if (got && e.type == EV_MOTION) {
            if (now - s_last_status_us >= EVENT_STATUS_GAP_US) send_status(&cfg, "motion");
            if (now - s_last_push_us >= (int64_t)cfg.notify_cooldown_s * 1000000LL) {
                char msg[96];
                snprintf(msg, sizeof(msg), TR("%s: motion detected (level %.0f %%)", "%s: Bewegung erkannt (Stärke %.0f %%)"), cfg.device_name, e.level);
                if (send_ntfy(&cfg, TR("Motion detected", "Bewegung erkannt"), msg, "warning,walking")) s_last_push_us = now;
            }
        } else if (got && e.type == EV_TEST) {
            send_ntfy(&cfg, "RuView Test", TR("Test notification from RuView", "Testbenachrichtigung von RuView"), "white_check_mark");
            send_status(&cfg, "status");
        } else if (got && e.type == EV_CLEAR) {
            if (now - s_last_status_us >= EVENT_STATUS_GAP_US) send_status(&cfg, "clear");
        } else if (got && e.type == EV_STATUS) {
            send_status(&cfg, "status");
        }
        if (now - s_last_status_us >= (int64_t)cfg.remote_interval_s * 1000000LL && now > 20000000LL) {
            send_status(&cfg, "status");
        }
        if (now - last_check >= 30000000LL) {
            last_check = now;
            check_internet();
        }
    }
}

void netmon_start(void)
{
    s_q = xQueueCreate(8, sizeof(ev_t));
    xTaskCreate(netmon_task, "netmon", 8192, NULL, 3, NULL);
}
