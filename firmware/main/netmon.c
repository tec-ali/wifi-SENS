/* Internet-Check + Push-Benachrichtigungen ueber ntfy (https://ntfy.sh) */
#include "netmon.h"
#include <string.h>
#include <stdio.h>
#include "freertos/FreeRTOS.h"
#include "freertos/queue.h"
#include "freertos/task.h"
#include "esp_http_client.h"
#include "esp_crt_bundle.h"
#include "esp_timer.h"
#include "esp_log.h"
#include "config.h"
#include "state.h"
#include "wifi_mgr.h"

#define TAG "netmon"

typedef enum { EV_MOTION, EV_TEST } ev_type_t;
typedef struct { ev_type_t type; float level; } ev_t;

static QueueHandle_t s_q;
static int64_t s_last_push_us = -1000000000000LL;

void netmon_motion_event(float level)
{
    ev_t e = { EV_MOTION, level };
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

static bool send_ntfy(const ruview_config_t *cfg, const char *title, const char *msg, const char *tags)
{
    if (!cfg->ntfy_topic[0]) return false;
    char url[160];
    snprintf(url, sizeof(url), "%s/%s", cfg->ntfy_server, cfg->ntfy_topic);
    esp_http_client_config_t c = {
        .url = url,
        .method = HTTP_METHOD_POST,
        .timeout_ms = 8000,
        .crt_bundle_attach = esp_crt_bundle_attach,
    };
    esp_http_client_handle_t h = esp_http_client_init(&c);
    esp_http_client_set_header(h, "Title", title);
    esp_http_client_set_header(h, "Tags", tags);
    esp_http_client_set_header(h, "Priority", "high");
    esp_http_client_set_post_field(h, msg, strlen(msg));
    esp_err_t err = esp_http_client_perform(h);
    int status = esp_http_client_get_status_code(h);
    esp_http_client_cleanup(h);
    bool ok = err == ESP_OK && status >= 200 && status < 300;
    if (!ok) ESP_LOGW(TAG, "ntfy fehlgeschlagen: %s / %d", esp_err_to_name(err), status);
    ruview_state_t *st = state_lock();
    st->ntfy_ok = ok;
    state_unlock();
    return ok;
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
            if (now - s_last_push_us >= (int64_t)cfg.notify_cooldown_s * 1000000LL) {
                char msg[96];
                snprintf(msg, sizeof(msg), "%s: Bewegung erkannt (Staerke %.0f %%)", cfg.device_name, e.level);
                if (send_ntfy(&cfg, "Bewegung erkannt", msg, "warning,walking")) s_last_push_us = now;
            }
        } else if (got && e.type == EV_TEST) {
            send_ntfy(&cfg, "RuView Test", "Testbenachrichtigung von RuView", "white_check_mark");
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
    xTaskCreate(netmon_task, "netmon", 6144, NULL, 3, NULL);
}
