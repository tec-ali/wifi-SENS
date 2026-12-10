/* WS2812-RGB-LED ueber RMT (ohne externe Komponente) */
#include "led.h"
#include <string.h>
#include "driver/rmt_tx.h"
#include "esp_timer.h"
#include "esp_log.h"
#include "sdkconfig.h"
#include "config.h"
#include "state.h"
#include "wifi_mgr.h"

#define TAG "led"

static rmt_channel_handle_t s_chan;
static rmt_encoder_handle_t s_enc;
static int64_t s_identify_until;
static float s_current_ma;
static uint32_t s_tick;

void led_init(void)
{
#if CONFIG_RUVIEW_LED_GPIO >= 0
    rmt_tx_channel_config_t cc = {
        .gpio_num = CONFIG_RUVIEW_LED_GPIO,
        .clk_src = RMT_CLK_SRC_DEFAULT,
        .resolution_hz = 10000000,          /* 0.1 us pro Tick */
        .mem_block_symbols = 48,
        .trans_queue_depth = 2,
    };
    if (rmt_new_tx_channel(&cc, &s_chan) != ESP_OK) { ESP_LOGW(TAG, "RMT nicht verfuegbar"); return; }
    rmt_bytes_encoder_config_t ec = {
        .bit0 = { .level0 = 1, .duration0 = 3, .level1 = 0, .duration1 = 9 },
        .bit1 = { .level0 = 1, .duration0 = 9, .level1 = 0, .duration1 = 3 },
        .flags.msb_first = 1,
    };
    if (rmt_new_bytes_encoder(&ec, &s_enc) != ESP_OK) return;
    rmt_enable(s_chan);
#endif
}

static void set_rgb(uint8_t r, uint8_t g, uint8_t b)
{
    if (!s_chan || !s_enc) return;
    uint8_t grb[3] = { g, r, b };
    rmt_transmit_config_t tc = { .loop_count = 0 };
    if (rmt_transmit(s_chan, s_enc, grb, sizeof(grb), &tc) == ESP_OK) {
        rmt_tx_wait_all_done(s_chan, 20);
    }
    /* grobe Schaetzung: ~12 mA pro Farbkanal bei voller Helligkeit */
    s_current_ma = (r + g + b) / 255.0f * 12.0f;
}

void led_identify(uint16_t seconds)
{
    s_identify_until = esp_timer_get_time() + (int64_t)seconds * 1000000LL;
}

float led_current_ma(void) { return s_current_ma; }

void led_tick(void)
{
    s_tick++;
    ruview_config_t cfg;
    config_get(&cfg);
    int64_t now = esp_timer_get_time();
    float k = cfg.led_brightness / 100.0f;
#define C(x) ((uint8_t)((x) * k))

    if (now < s_identify_until) {               /* weiss blinken */
        if (s_tick % 4 < 2) set_rgb(255, 255, 255); else set_rgb(0, 0, 0);
        return;
    }
    if (!cfg.led_enabled) { set_rgb(0, 0, 0); return; }

    wifi_info_t wi;
    wifi_mgr_get_info(&wi);
    if (!wi.sta_connected) {
        if (wi.ap_active) { if (s_tick % 10 < 5) set_rgb(0, 0, C(255)); else set_rgb(0, 0, 0); }
        else set_rgb(C(255), C(140), 0);         /* verbindet: gelb */
        return;
    }
    ruview_state_t st;
    state_copy(&st);
    if (st.calibrating)      { if (s_tick % 4 < 2) set_rgb(C(160), 0, C(255)); else set_rgb(0, 0, 0); }
    else if (st.motion)      set_rgb(C(255), 0, 0);
    else if (st.presence)    set_rgb(0, C(200), C(200));
    else                     set_rgb(0, C(80), 0);
#undef C
}
