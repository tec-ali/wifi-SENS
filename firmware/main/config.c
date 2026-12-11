#include "config.h"
#include <string.h>
#include <stddef.h>
#include "nvs.h"
#include "esp_log.h"
#include "freertos/FreeRTOS.h"
#include "freertos/semphr.h"
#include "sdkconfig.h"

#define TAG "config"
#define NS  "ruview"
#define KEY "cfg"
#define CFG_MAGIC 0x52560001u

typedef struct {
    uint32_t magic;
    ruview_config_t cfg;
} stored_t;

static ruview_config_t s_cfg;
static SemaphoreHandle_t s_lock;

static float clampf(float v, float lo, float hi) { return v < lo ? lo : (v > hi ? hi : v); }
static int   clampi(int v, int lo, int hi)       { return v < lo ? lo : (v > hi ? hi : v); }

void config_defaults(ruview_config_t *c)
{
    memset(c, 0, sizeof(*c));
    strlcpy(c->device_name, "RuView C6", sizeof(c->device_name));
    strlcpy(c->wifi_ssid, CONFIG_RUVIEW_WIFI_SSID, sizeof(c->wifi_ssid));
    strlcpy(c->wifi_pass, CONFIG_RUVIEW_WIFI_PASS, sizeof(c->wifi_pass));
    c->range_m           = 5.0f;
    c->sensitivity       = 60;
    c->sample_rate_hz    = 50;
    c->tx_power_dbm      = 18;
    c->motion_hold_s     = 5;
    c->vitals_enabled    = true;
    c->baseline          = 0.0f;
    c->led_enabled       = true;
    c->led_brightness    = 20;
    strlcpy(c->ntfy_server, "https://ntfy.sh", sizeof(c->ntfy_server));
    c->notify_cooldown_s = 300;
    c->ina219_enabled    = false;
    c->ina219_sda        = 6;
    c->ina219_scl        = 7;
    c->ina219_shunt_ohm  = 0.1f;
    c->supply_voltage    = 5.0f;
    c->remote_enabled    = true;
    c->remote_interval_s = 1800;
    strlcpy(c->lang, "en", sizeof(c->lang));
}

static void clamp_cfg(ruview_config_t *c)
{
    c->device_name[sizeof(c->device_name) - 1] = 0;
    c->wifi_ssid[sizeof(c->wifi_ssid) - 1] = 0;
    c->wifi_pass[sizeof(c->wifi_pass) - 1] = 0;
    c->ntfy_server[sizeof(c->ntfy_server) - 1] = 0;
    c->ntfy_topic[sizeof(c->ntfy_topic) - 1] = 0;
    if (strcmp(c->lang, "de") != 0) strlcpy(c->lang, "en", sizeof(c->lang));
    c->range_m           = clampf(c->range_m, 0.5f, 10.0f);
    c->sensitivity       = clampi(c->sensitivity, 1, 100);
    c->sample_rate_hz    = clampi(c->sample_rate_hz / 10 * 10, 10, 100);
    c->tx_power_dbm      = clampi(c->tx_power_dbm, 2, 20);
    c->motion_hold_s     = clampi(c->motion_hold_s, 1, 600);
    c->baseline          = clampf(c->baseline, 0.0f, 1.0f);
    c->baseline_partner  = clampf(c->baseline_partner, 0.0f, 1.0f);
    c->led_brightness    = clampi(c->led_brightness, 1, 100);
    c->notify_cooldown_s = clampi(c->notify_cooldown_s, 5, 3600);
    c->ina219_sda        = clampi(c->ina219_sda, 0, 30);
    c->ina219_scl        = clampi(c->ina219_scl, 0, 30);
    c->ina219_shunt_ohm  = clampf(c->ina219_shunt_ohm, 0.001f, 10.0f);
    c->supply_voltage    = clampf(c->supply_voltage, 1.0f, 24.0f);
    c->remote_interval_s = clampi(c->remote_interval_s, 600, 7200);
}

static esp_err_t save(const ruview_config_t *c)
{
    nvs_handle_t h;
    esp_err_t err = nvs_open(NS, NVS_READWRITE, &h);
    if (err != ESP_OK) return err;
    stored_t st = { .magic = CFG_MAGIC, .cfg = *c };
    err = nvs_set_blob(h, KEY, &st, sizeof(st));
    if (err == ESP_OK) err = nvs_commit(h);
    nvs_close(h);
    return err;
}

void config_init(void)
{
    s_lock = xSemaphoreCreateMutex();
    config_defaults(&s_cfg);

    nvs_handle_t h;
    if (nvs_open(NS, NVS_READONLY, &h) == ESP_OK) {
        stored_t st;
        size_t len = sizeof(st);
        /* older versions store a shorter blob: new fields keep their defaults */
        const size_t hdr = offsetof(stored_t, cfg);
        if (nvs_get_blob(h, KEY, &st, &len) == ESP_OK && len > hdr && len <= sizeof(st) &&
            st.magic == CFG_MAGIC) {
            memcpy(&s_cfg, &st.cfg, len - hdr);
            ESP_LOGI(TAG, "Config loaded (%u bytes)", (unsigned)len);
        } else {
            ESP_LOGW(TAG, "No valid config, using defaults");
        }
        nvs_close(h);
    }
    if (s_cfg.wifi_ssid[0] == 0 && CONFIG_RUVIEW_WIFI_SSID[0] != 0) {
        strlcpy(s_cfg.wifi_ssid, CONFIG_RUVIEW_WIFI_SSID, sizeof(s_cfg.wifi_ssid));
        strlcpy(s_cfg.wifi_pass, CONFIG_RUVIEW_WIFI_PASS, sizeof(s_cfg.wifi_pass));
    }
    clamp_cfg(&s_cfg);
}

void config_get(ruview_config_t *out)
{
    xSemaphoreTake(s_lock, portMAX_DELAY);
    *out = s_cfg;
    xSemaphoreGive(s_lock);
}

esp_err_t config_set(const ruview_config_t *in)
{
    ruview_config_t c = *in;
    clamp_cfg(&c);
    xSemaphoreTake(s_lock, portMAX_DELAY);
    s_cfg = c;
    xSemaphoreGive(s_lock);
    esp_err_t err = save(&c);
    if (err != ESP_OK) ESP_LOGE(TAG, "Saving failed: %s", esp_err_to_name(err));
    return err;
}

void config_factory_reset(void)
{
    nvs_handle_t h;
    if (nvs_open(NS, NVS_READWRITE, &h) == ESP_OK) {
        nvs_erase_all(h);
        nvs_commit(h);
        nvs_close(h);
    }
}

bool config_is_de(void)
{
    return s_cfg.lang[0] == 'd' && s_cfg.lang[1] == 'e';
}
