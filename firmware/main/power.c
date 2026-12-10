/*
 * Stromverbrauch:
 *  - mit INA219 (I2C, optional): echte Messung von Spannung/Strom.
 *  - ohne Sensor: Schaetzung aus Funkzustand, Paketrate, TX-Leistung, LED.
 *    Grundlage sind typische Werte aus dem ESP32-C6-Datenblatt.
 */
#include "power.h"
#include "driver/i2c_master.h"
#include "esp_log.h"
#include "config.h"
#include "state.h"
#include "led.h"

#define TAG "power"
#define INA219_ADDR 0x40

static i2c_master_bus_handle_t s_bus;
static i2c_master_dev_handle_t s_dev;
static bool s_ina_ok;

static esp_err_t ina_write(uint8_t reg, uint16_t v)
{
    uint8_t b[3] = { reg, v >> 8, v & 0xff };
    return i2c_master_transmit(s_dev, b, 3, 50);
}

static esp_err_t ina_read(uint8_t reg, uint16_t *v)
{
    uint8_t r[2];
    esp_err_t err = i2c_master_transmit_receive(s_dev, &reg, 1, r, 2, 50);
    if (err == ESP_OK) *v = (r[0] << 8) | r[1];
    return err;
}

static void ina_deinit(void)
{
    if (s_dev) { i2c_master_bus_rm_device(s_dev); s_dev = NULL; }
    if (s_bus) { i2c_del_master_bus(s_bus); s_bus = NULL; }
    s_ina_ok = false;
}

static void ina_init(const ruview_config_t *cfg)
{
    ina_deinit();
    if (!cfg->ina219_enabled) return;
    i2c_master_bus_config_t bc = {
        .i2c_port = -1,
        .sda_io_num = cfg->ina219_sda,
        .scl_io_num = cfg->ina219_scl,
        .clk_source = I2C_CLK_SRC_DEFAULT,
        .glitch_ignore_cnt = 7,
        .flags.enable_internal_pullup = true,
    };
    if (i2c_new_master_bus(&bc, &s_bus) != ESP_OK) { ESP_LOGE(TAG, "I2C-Bus Fehler"); return; }
    i2c_device_config_t dc = {
        .dev_addr_length = I2C_ADDR_BIT_LEN_7,
        .device_address = INA219_ADDR,
        .scl_speed_hz = 100000,
    };
    if (i2c_master_bus_add_device(s_bus, &dc, &s_dev) != ESP_OK) { ina_deinit(); return; }
    /* 32 V Bus, +-320 mV Shunt, 12 bit, kontinuierlich */
    if (ina_write(0x00, 0x399F) != ESP_OK) {
        ESP_LOGW(TAG, "INA219 antwortet nicht (SDA %d, SCL %d)", cfg->ina219_sda, cfg->ina219_scl);
        ina_deinit();
        return;
    }
    s_ina_ok = true;
    ESP_LOGI(TAG, "INA219 aktiv");
}

void power_init(void)
{
    ruview_config_t cfg;
    config_get(&cfg);
    ina_init(&cfg);
}

void power_reconfigure(void) { power_init(); }

void power_reset_energy(void)
{
    ruview_state_t *st = state_lock();
    st->energy_mwh = 0;
    state_unlock();
}

static bool measure(const ruview_config_t *cfg, float *v, float *ma)
{
    if (!s_ina_ok) return false;
    uint16_t sh, bus;
    if (ina_read(0x01, &sh) != ESP_OK || ina_read(0x02, &bus) != ESP_OK) return false;
    float shunt_v = (int16_t)sh * 10e-6f;
    *v = ((bus >> 3) * 4) / 1000.0f;
    *ma = shunt_v / cfg->ina219_shunt_ohm * 1000.0f;
    return true;
}

static float estimate_ma(const ruview_config_t *cfg, const ruview_state_t *st)
{
    /* CPU 160 MHz + Funk dauerhaft im Empfang (kein Modem-Sleep) */
    float ma = 32.0f + 46.0f;
    /* Sendebursts: Ping-Anfrage + ACKs, ~0.35 ms Luftzeit pro Paket */
    float tx_ma = 120.0f + 9.0f * cfg->tx_power_dbm;
    float duty = st->csi_rate_hz * 0.00035f * 2.0f;
    if (duty > 0.5f) duty = 0.5f;
    ma += duty * (tx_ma - 46.0f);
    ma += led_current_ma();
    return ma;
}

void power_update(float dt_s)
{
    ruview_config_t cfg;
    config_get(&cfg);
    ruview_state_t snap;
    state_copy(&snap);

    float v, ma;
    bool measured = measure(&cfg, &v, &ma);
    if (!measured) {
        v = cfg.supply_voltage;
        ma = estimate_ma(&cfg, &snap);
    }
    float mw = v * ma;

    ruview_state_t *st = state_lock();
    st->power_measured = measured;
    st->voltage_v = v;
    st->current_ma = st->current_ma > 0 ? st->current_ma * 0.7f + ma * 0.3f : ma;
    st->power_mw = st->voltage_v * st->current_ma;
    st->energy_mwh += mw * dt_s / 3600.0f;
    state_unlock();
}
