/* Firmware updates from the GitHub releases (over the air) */
#include "ota.h"
#include <string.h>
#include <stdio.h>
#include <stdlib.h>
#include "freertos/FreeRTOS.h"
#include "freertos/task.h"
#include "freertos/semphr.h"
#include "esp_log.h"
#include "esp_timer.h"
#include "esp_system.h"
#include "esp_ota_ops.h"
#include "esp_app_desc.h"
#include "esp_http_client.h"
#include "esp_https_ota.h"
#include "esp_crt_bundle.h"
#include "wifi_mgr.h"

#define TAG "ota"

#define REPO           "tec-ali/wifi-SENS"
#define LATEST_URL     "https://github.com/" REPO "/releases/latest"
#define ASSET          "ruview-c6-app.bin"
#define FIRST_CHECK_US (90LL * 1000000LL)          /* 90 s after boot */
#define CHECK_EVERY_US (6LL * 3600LL * 1000000LL)  /* then every 6 hours */
#define MARK_VALID_US  (30LL * 1000000LL)          /* new firmware counts as good after 30 s on WiFi */
#define MARK_VALID_MAX (300LL * 1000000LL)         /* ... or after 5 min in any case */

#define BIT_CHECK   (1 << 0)
#define BIT_INSTALL (1 << 1)

static SemaphoreHandle_t s_mx;
static TaskHandle_t s_task;
static ota_info_t s_info = { .state = "idle" };
static const esp_partition_t *s_ready_part;   /* slot holding the downloaded update */
static char s_ready_ver[16];

/* ---------- helpers ---------- */

static void set_state(const char *state, const char *err)
{
    xSemaphoreTake(s_mx, portMAX_DELAY);
    strlcpy(s_info.state, state, sizeof(s_info.state));
    if (err) strlcpy(s_info.err, err, sizeof(s_info.err));
    xSemaphoreGive(s_mx);
    if (err && err[0]) ESP_LOGW(TAG, "%s: %s", state, err);
}

static void set_progress(int p)
{
    xSemaphoreTake(s_mx, portMAX_DELAY);
    s_info.progress = p;
    xSemaphoreGive(s_mx);
}

/* "v1.5.0" / "1.5.0" -> 1005000; 0 if not a version */
static long version_num(const char *v)
{
    if (*v == 'v' || *v == 'V') v++;
    int a = 0, b = 0, c = 0;
    if (sscanf(v, "%d.%d.%d", &a, &b, &c) < 2) return 0;
    return a * 1000000L + b * 1000L + c;
}

/* ---------- 1. which release is the newest? ---------- */

/* GitHub answers /releases/latest with a redirect to /releases/tag/<tag>.
 * Reading that header is much lighter than the JSON API. */
static esp_err_t on_http_event(esp_http_client_event_t *e)
{
    if (e->event_id == HTTP_EVENT_ON_HEADER && e->user_data &&
        !strcasecmp(e->header_key, "Location")) {
        strlcpy((char *)e->user_data, e->header_value, 256);
    }
    return ESP_OK;
}

static bool fetch_latest_tag(char *tag, size_t len)
{
    char *loc = calloc(1, 256);
    if (!loc) return false;
    esp_http_client_config_t c = {
        .url = LATEST_URL,
        .method = HTTP_METHOD_HEAD,
        .timeout_ms = 10000,
        .disable_auto_redirect = true,
        .crt_bundle_attach = esp_crt_bundle_attach,
        .event_handler = on_http_event,
        .user_data = loc,
        .buffer_size = 2048,
    };
    esp_http_client_handle_t h = esp_http_client_init(&c);
    bool ok = false;
    if (h) {
        esp_http_client_set_header(h, "User-Agent", "RuView-OTA");
        esp_err_t err = esp_http_client_perform(h);
        int status = esp_http_client_get_status_code(h);
        esp_http_client_cleanup(h);
        const char *p = strstr(loc, "/releases/tag/");
        if (err == ESP_OK && status >= 300 && status < 400 && p) {
            p += strlen("/releases/tag/");
            size_t n = strcspn(p, "/?#\r\n");
            if (n > 0 && n < len) {
                memcpy(tag, p, n);
                tag[n] = 0;
                ok = true;
            }
        } else {
            char m[64];
            snprintf(m, sizeof(m), "check failed: %s / HTTP %d", esp_err_to_name(err), status);
            set_state("failed", m);
            free(loc);
            return false;
        }
    }
    free(loc);
    if (!ok) set_state("failed", "no release found");
    return ok;
}

/* ---------- 2. download into the free slot ---------- */

static bool download(const char *tag)
{
    char url[160];
    snprintf(url, sizeof(url), "https://github.com/" REPO "/releases/download/%s/" ASSET, tag);
    esp_http_client_config_t hc = {
        .url = url,
        .timeout_ms = 15000,
        .crt_bundle_attach = esp_crt_bundle_attach,
        .buffer_size = 4096,       /* GitHub sends large headers */
        .buffer_size_tx = 2048,    /* the redirect URL to the file is long */
        .keep_alive_enable = true,
    };
    esp_https_ota_config_t oc = { .http_config = &hc };

    const esp_partition_t *target = esp_ota_get_next_update_partition(NULL);
    if (!target) { set_state("failed", "no free app slot (flash the full image once)"); return false; }

    set_progress(0);
    set_state("downloading", "");
    esp_https_ota_handle_t ota = NULL;
    esp_err_t err = esp_https_ota_begin(&oc, &ota);
    if (err != ESP_OK) {
        char m[64];
        snprintf(m, sizeof(m), "download failed: %s", esp_err_to_name(err));
        set_state("failed", m);
        return false;
    }

    /* make sure this really is RuView firmware */
    esp_app_desc_t desc;
    if (esp_https_ota_get_img_desc(ota, &desc) != ESP_OK ||
        strcmp(desc.project_name, esp_app_get_description()->project_name) != 0) {
        esp_https_ota_abort(ota);
        set_state("failed", "file is not RuView firmware");
        return false;
    }
    /* the release tag and the firmware inside must agree, otherwise the
     * sensor would download the same file again and again */
    if (version_num(desc.version) <= version_num(esp_app_get_description()->version)) {
        esp_https_ota_abort(ota);
        set_state("current", "");
        return false;
    }

    int size = esp_https_ota_get_image_size(ota);
    while ((err = esp_https_ota_perform(ota)) == ESP_ERR_HTTPS_OTA_IN_PROGRESS) {
        int read = esp_https_ota_get_image_len_read(ota);
        if (size > 0) set_progress(read * 100 / size);
    }
    if (err != ESP_OK || !esp_https_ota_is_complete_data_received(ota)) {
        esp_https_ota_abort(ota);
        char m[64];
        snprintf(m, sizeof(m), "download incomplete: %s", esp_err_to_name(err));
        set_state("failed", m);
        return false;
    }

    /* esp_https_ota_finish() checks the image and makes it the boot slot.
     * We switch the boot slot back right away: the update is only used
     * when the user taps "Install". */
    err = esp_https_ota_finish(ota);
    if (err != ESP_OK) {
        char m[64];
        snprintf(m, sizeof(m), "image invalid: %s", esp_err_to_name(err));
        set_state("failed", m);
        return false;
    }
    esp_ota_set_boot_partition(esp_ota_get_running_partition());

    s_ready_part = target;
    strlcpy(s_ready_ver, desc.version, sizeof(s_ready_ver));
    set_progress(100);
    set_state("ready", "");
    ESP_LOGI(TAG, "Update %s downloaded to %s, waiting for install", desc.version, target->label);
    return true;
}

/* ---------- task ---------- */

static void check(void)
{
    if (!wifi_mgr_connected()) { set_state("failed", "no WiFi"); return; }
    set_state("checking", "");
    char tag[16];
    if (!fetch_latest_tag(tag, sizeof(tag))) {
        if (s_ready_part) set_state("ready", "");   /* keep the downloaded update */
        return;
    }

    xSemaphoreTake(s_mx, portMAX_DELAY);
    strlcpy(s_info.latest, tag[0] == 'v' || tag[0] == 'V' ? tag + 1 : tag, sizeof(s_info.latest));
    xSemaphoreGive(s_mx);

    long cur = version_num(esp_app_get_description()->version);
    long now = version_num(tag);
    if (now <= cur) { set_state("current", ""); return; }
    if (s_ready_part && now <= version_num(s_ready_ver)) { set_state("ready", ""); return; }
    s_ready_part = NULL;   /* an even newer release replaces the downloaded one */
    ESP_LOGI(TAG, "New firmware %s available (running %s)", tag, esp_app_get_description()->version);
    download(tag);
}

static void install(void)
{
    if (!s_ready_part) return;
    set_state("installing", "");
    esp_err_t err = esp_ota_set_boot_partition(s_ready_part);
    if (err != ESP_OK) {
        char m[64];
        snprintf(m, sizeof(m), "install failed: %s", esp_err_to_name(err));
        set_state("failed", m);
        return;
    }
    ESP_LOGI(TAG, "Installing %s, restarting", s_ready_ver);
    vTaskDelay(pdMS_TO_TICKS(1500));   /* let the app receive the answer */
    esp_restart();
}

/* A freshly installed firmware must prove itself, otherwise the bootloader
 * goes back to the previous one on the next restart. */
static void confirm_running_image(void)
{
    static bool done;
    if (done) return;
    esp_ota_img_states_t st;
    if (esp_ota_get_state_partition(esp_ota_get_running_partition(), &st) != ESP_OK ||
        st != ESP_OTA_IMG_PENDING_VERIFY) { done = true; return; }
    int64_t up = esp_timer_get_time();
    if ((wifi_mgr_connected() && up > MARK_VALID_US) || up > MARK_VALID_MAX) {
        esp_ota_mark_app_valid_cancel_rollback();
        ESP_LOGI(TAG, "New firmware confirmed");
        done = true;
    }
}

static void ota_task(void *arg)
{
    int64_t next_check = FIRST_CHECK_US;
    for (;;) {
        uint32_t bits = 0;
        xTaskNotifyWait(0, UINT32_MAX, &bits, pdMS_TO_TICKS(5000));
        confirm_running_image();
        if (bits & BIT_INSTALL) install();
        int64_t now = esp_timer_get_time();
        if ((bits & BIT_CHECK) || (now >= next_check && wifi_mgr_connected())) {
            check();
            next_check = esp_timer_get_time() + CHECK_EVERY_US;
        }
    }
}

void ota_start(void)
{
    s_mx = xSemaphoreCreateMutex();
    xTaskCreate(ota_task, "ota", 8192, NULL, 2, &s_task);
}

void ota_check_now(void)
{
    if (s_task) xTaskNotify(s_task, BIT_CHECK, eSetBits);
}

bool ota_install(void)
{
    if (!s_ready_part || !s_task) return false;
    xTaskNotify(s_task, BIT_INSTALL, eSetBits);
    return true;
}

void ota_get_info(ota_info_t *out)
{
    xSemaphoreTake(s_mx, portMAX_DELAY);
    *out = s_info;
    xSemaphoreGive(s_mx);
}
