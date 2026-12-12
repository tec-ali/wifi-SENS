/*
 * RuView C6 - WiFi sensing firmware for the ESP32-C6
 * Motion, presence, breathing and heart rate (experimental) from WiFi CSI.
 */
#include "freertos/FreeRTOS.h"
#include "freertos/task.h"
#include "nvs_flash.h"
#include "esp_log.h"
#include "config.h"
#include "state.h"
#include "wifi_mgr.h"
#include "dsp.h"
#include "power.h"
#include "led.h"
#include "netmon.h"
#include "web.h"
#include "ble_prov.h"
#include "ota.h"

#define TAG "main"

void app_main(void)
{
    esp_err_t err = nvs_flash_init();
    if (err == ESP_ERR_NVS_NO_FREE_PAGES || err == ESP_ERR_NVS_NEW_VERSION_FOUND) {
        ESP_ERROR_CHECK(nvs_flash_erase());
        err = nvs_flash_init();
    }
    ESP_ERROR_CHECK(err);

    ESP_LOGI(TAG, "RuView C6 v%s starting", RUVIEW_FW_VERSION);
    config_init();
    state_init();
    led_init();
    power_init();
    dsp_start();
    wifi_mgr_start();
    netmon_start();
    web_start();
    ble_prov_start();
    ota_start();

    TickType_t last = xTaskGetTickCount();
    uint32_t tick = 0;
    for (;;) {
        vTaskDelayUntil(&last, pdMS_TO_TICKS(100));
        tick++;
        led_tick();
        if (tick % 5 == 0) {
            power_update(0.5f);
            web_broadcast_live();
        }
    }
}
