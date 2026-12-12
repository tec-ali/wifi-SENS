idf_component_register(
    SRCS "main.c" "config.c" "state.c" "wifi_mgr.c" "csi.c" "dsp.c"
         "power.c" "led.c" "netmon.c" "web.c" "ble_prov.c" "partner.c" "ota.c" "vitals.c"
    INCLUDE_DIRS "."
    REQUIRES nvs_flash esp_wifi esp_netif esp_event esp_timer esp_http_server
             esp_http_client esp-tls json driver esp_driver_i2c esp_driver_rmt app_update esp_https_ota
             mbedtls lwip bt
)
