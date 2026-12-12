/*
 * HTTP API + WebSocket for the iOS app.
 *
 *  GET  /                 setup/status page (browser)
 *  GET  /api/status       device and network info
 *  GET  /api/config       settings
 *  POST /api/config       change settings (partial, JSON)
 *  GET  /api/scan         nearby WiFi networks
 *  POST /api/wifi         {"ssid","pass"} save + restart
 *  POST /api/command      {"cmd": "..."}
 *  GET  /ws               WebSocket, live data twice per second
 */
#include "web.h"
#include <string.h>
#include <stdlib.h>
#include "esp_http_server.h"
#include "esp_log.h"
#include "esp_system.h"
#include "esp_timer.h"
#include "esp_app_desc.h"
#include "esp_chip_info.h"
#include "esp_idf_version.h"
#include "cJSON.h"
#include "config.h"
#include "state.h"
#include "wifi_mgr.h"
#include "csi.h"
#include "dsp.h"
#include "power.h"
#include "led.h"
#include "netmon.h"
#include "ota.h"
#include "partner.h"
#include "esp_mac.h"
#include <stdio.h>

#define TAG "web"

static httpd_handle_t s_server;
static esp_timer_handle_t s_restart_timer;

static const char *INDEX_HTML =
"<!DOCTYPE html><html lang=en><head><meta charset=utf-8>"
"<meta name=viewport content='width=device-width,initial-scale=1'><title>RuView C6</title>"
"<style>body{font-family:-apple-system,sans-serif;background:#0b0f14;color:#e6edf3;margin:0;padding:20px;max-width:520px}"
"h1{font-size:22px}.c{background:#161b22;border-radius:12px;padding:14px;margin:12px 0}"
"input,select,button{width:100%;padding:10px;margin:6px 0;border-radius:8px;border:1px solid #30363d;background:#0d1117;color:#e6edf3;box-sizing:border-box}"
"button{background:#2f81f7;border:0;font-weight:600}.k{color:#8b949e}.v{font-size:20px;font-weight:600}</style></head><body>"
"<h1>RuView C6</h1>"
"<div class=c><div class=k>Status</div><div id=s class=v>...</div></div>"
"<div class=c><b>Set up WiFi</b><button onclick=scan()>Scan networks</button>"
"<select id=l onchange=\"ssid.value=this.value\"></select>"
"<input id=ssid placeholder=SSID><input id=pw type=password placeholder=Password>"
"<button onclick=save()>Save &amp; restart</button></div>"
"<p class=k>Use the RuView app for all features.</p>"
"<script>"
"async function st(){try{let s=await(await fetch('/api/status')).json();"
"document.getElementById('s').innerText=s.wifi.connected?('Connected to '+s.wifi.ssid+' \\u2013 IP '+s.wifi.ip):'Not connected (setup mode)';}catch(e){}}"
"async function scan(){let r=await(await fetch('/api/scan')).json();let l=document.getElementById('l');"
"l.innerHTML='<option>Choose network...</option>'+r.map(n=>'<option>'+n.ssid+'</option>').join('');}"
"async function save(){await fetch('/api/wifi',{method:'POST',body:JSON.stringify({ssid:ssid.value,pass:pw.value})});"
"document.getElementById('s').innerText='Saved, restarting...';}"
"st();setInterval(st,3000);</script></body></html>";

/* ---------- helpers ---------- */

static esp_err_t send_json(httpd_req_t *req, cJSON *root)
{
    char *txt = cJSON_PrintUnformatted(root);
    cJSON_Delete(root);
    if (!txt) return httpd_resp_send_500(req);
    httpd_resp_set_type(req, "application/json");
    httpd_resp_set_hdr(req, "Cache-Control", "no-store");
    esp_err_t err = httpd_resp_sendstr(req, txt);
    free(txt);
    return err;
}

static cJSON *read_json(httpd_req_t *req)
{
    if (req->content_len <= 0 || req->content_len > 2048) return NULL;
    char *buf = malloc(req->content_len + 1);
    if (!buf) return NULL;
    int got = 0;
    while (got < req->content_len) {
        int r = httpd_req_recv(req, buf + got, req->content_len - got);
        if (r <= 0) { free(buf); return NULL; }
        got += r;
    }
    buf[got] = 0;
    cJSON *j = cJSON_Parse(buf);
    free(buf);
    return j;
}

static void restart_cb(void *arg) { esp_restart(); }

static void schedule_restart(void)
{
    esp_timer_stop(s_restart_timer);
    esp_timer_start_once(s_restart_timer, 800000);
}

static const char *vitals_str(vitals_state_t v)
{
    switch (v) {
    case VITALS_OFF: return "off";
    case VITALS_COLLECTING: return "collecting";
    case VITALS_ABSENT: return "absent";
    case VITALS_MOTION: return "motion";
    case VITALS_OK: return "ok";
    }
    return "off";
}

static const char *reset_reason_str(void)
{
    switch (esp_reset_reason()) {
    case ESP_RST_POWERON: return "Power on";
    case ESP_RST_SW: return "Software restart";
    case ESP_RST_PANIC: return "Crash";
    case ESP_RST_INT_WDT:
    case ESP_RST_TASK_WDT:
    case ESP_RST_WDT: return "Watchdog";
    case ESP_RST_BROWNOUT: return "Brownout";
    case ESP_RST_DEEPSLEEP: return "Deep-Sleep";
    default: return "Other";
    }
}

/* ---------- JSON builders ---------- */

static cJSON *config_json(const ruview_config_t *c)
{
    cJSON *j = cJSON_CreateObject();
    cJSON_AddStringToObject(j, "device_name", c->device_name);
    cJSON_AddStringToObject(j, "wifi_ssid", c->wifi_ssid);
    cJSON_AddNumberToObject(j, "range_m", c->range_m);
    cJSON_AddNumberToObject(j, "sensitivity", c->sensitivity);
    cJSON_AddNumberToObject(j, "sample_rate_hz", c->sample_rate_hz);
    cJSON_AddNumberToObject(j, "tx_power_dbm", c->tx_power_dbm);
    cJSON_AddNumberToObject(j, "motion_hold_s", c->motion_hold_s);
    cJSON_AddBoolToObject(j, "vitals_enabled", c->vitals_enabled);
    cJSON_AddNumberToObject(j, "baseline", c->baseline);
    cJSON_AddBoolToObject(j, "led_enabled", c->led_enabled);
    cJSON_AddNumberToObject(j, "led_brightness", c->led_brightness);
    cJSON_AddStringToObject(j, "ntfy_server", c->ntfy_server);
    cJSON_AddStringToObject(j, "ntfy_topic", c->ntfy_topic);
    cJSON_AddNumberToObject(j, "notify_cooldown_s", c->notify_cooldown_s);
    cJSON_AddBoolToObject(j, "ina219_enabled", c->ina219_enabled);
    cJSON_AddNumberToObject(j, "ina219_sda", c->ina219_sda);
    cJSON_AddNumberToObject(j, "ina219_scl", c->ina219_scl);
    cJSON_AddNumberToObject(j, "ina219_shunt_ohm", c->ina219_shunt_ohm);
    cJSON_AddNumberToObject(j, "supply_voltage", c->supply_voltage);
    cJSON_AddBoolToObject(j, "remote_enabled", c->remote_enabled);
    cJSON_AddBoolToObject(j, "still_presence", c->still_presence);
    cJSON_AddNumberToObject(j, "still_hold_s", c->still_hold_s);
    cJSON_AddNumberToObject(j, "remote_interval_s", c->remote_interval_s);
    char pm[18] = "";
    static const uint8_t zero[6] = { 0 };
    if (memcmp(c->partner_mac, zero, 6) != 0) snprintf(pm, sizeof(pm), MACSTR, MAC2STR(c->partner_mac));
    cJSON_AddStringToObject(j, "partner_mac", pm);
    cJSON_AddNumberToObject(j, "threshold_index", dsp_threshold(c->range_m, c->sensitivity));
    return j;
}

static cJSON *live_json(void)
{
    ruview_state_t s;
    state_copy(&s);
    ruview_config_t c;
    config_get(&c);
    cJSON *j = cJSON_CreateObject();
    cJSON_AddStringToObject(j, "t", "live");
    cJSON_AddNumberToObject(j, "up", (double)(esp_timer_get_time() / 1000000));
    cJSON_AddBoolToObject(j, "motion", s.motion);
    cJSON_AddBoolToObject(j, "presence", s.presence);
    cJSON_AddStringToObject(j, "presence_src", s.presence_src);
    cJSON_AddNumberToObject(j, "level", (int)(s.motion_level * 10) / 10.0);
    cJSON_AddNumberToObject(j, "index", (int)(s.motion_index * 100) / 100.0);
    cJSON_AddNumberToObject(j, "events", s.motion_events);
    cJSON_AddNumberToObject(j, "thr", (int)(dsp_threshold(c.range_m, c.sensitivity) * 100) / 100.0);
    cJSON_AddNumberToObject(j, "floor", (int)(s.noise_floor * 10000) / 10000.0);
    cJSON_AddNumberToObject(j, "auto_recal", s.auto_recal);
    int64_t since = s.last_motion_us > 0 ? (esp_timer_get_time() - s.last_motion_us) / 1000000 : -1;
    cJSON_AddNumberToObject(j, "last_motion_s", (double)since);

    cJSON *v = cJSON_AddObjectToObject(j, "vitals");
    cJSON_AddStringToObject(v, "state", vitals_str(s.vitals_state));
    cJSON_AddNumberToObject(v, "progress", (int)(s.vitals_progress * 100) / 100.0);
    cJSON_AddNumberToObject(v, "breath_bpm", (int)(s.breath_bpm * 10) / 10.0);
    cJSON_AddNumberToObject(v, "breath_conf", (int)(s.breath_conf * 100) / 100.0);
    cJSON_AddNumberToObject(v, "heart_bpm", (int)(s.heart_bpm * 10) / 10.0);
    cJSON_AddNumberToObject(v, "heart_conf", (int)(s.heart_conf * 100) / 100.0);

    cJSON *cs = cJSON_AddObjectToObject(j, "csi");
    cJSON_AddNumberToObject(cs, "rate", (int)(s.csi_rate_hz * 10) / 10.0);
    cJSON_AddNumberToObject(cs, "rssi", s.rssi);
    cJSON_AddNumberToObject(cs, "packets", s.csi_packets);
    cJSON_AddBoolToObject(cs, "running", csi_running());
    int n = s.amp_n > RUVIEW_MAX_SC ? RUVIEW_MAX_SC : s.amp_n;
    int amp[RUVIEW_MAX_SC];
    for (int i = 0; i < n; i++) amp[i] = s.amp[i];
    cJSON_AddItemToObject(cs, "amp", cJSON_CreateIntArray(amp, n));

    cJSON *p = cJSON_AddObjectToObject(j, "power");
    cJSON_AddBoolToObject(p, "measured", s.power_measured);
    cJSON_AddNumberToObject(p, "v", (int)(s.voltage_v * 100) / 100.0);
    cJSON_AddNumberToObject(p, "ma", (int)(s.current_ma * 10) / 10.0);
    cJSON_AddNumberToObject(p, "mw", (int)(s.power_mw));
    cJSON_AddNumberToObject(p, "mwh", (int)(s.energy_mwh * 100) / 100.0);

    cJSON *lk = cJSON_AddArrayToObject(j, "links");
    for (int i = 0; i < 2; i++) {
        cJSON *o = cJSON_CreateObject();
        cJSON_AddNumberToObject(o, "level", (int)(s.link_level[i] * 10) / 10.0);
        cJSON_AddNumberToObject(o, "index", (int)(s.link_index[i] * 100) / 100.0);
        cJSON_AddBoolToObject(o, "motion", s.link_motion[i]);
        cJSON_AddNumberToObject(o, "rate", (int)(s.link_rate[i] * 10) / 10.0);
        cJSON_AddNumberToObject(o, "breath_conf", (int)(s.link_breath_conf[i] * 100) / 100.0);
        cJSON_AddItemToArray(lk, o);
    }
    cJSON *pa = cJSON_AddObjectToObject(j, "partner");
    cJSON_AddBoolToObject(pa, "configured", s.partner_configured);
    cJSON_AddBoolToObject(pa, "seen", s.partner_seen);
    cJSON_AddStringToObject(pa, "name", s.partner_name);
    cJSON_AddNumberToObject(pa, "rssi", s.partner_rssi);
    cJSON_AddNumberToObject(pa, "their_level", (int)s.partner_their_level);
    cJSON_AddBoolToObject(pa, "their_motion", s.partner_their_motion);
    cJSON_AddBoolToObject(pa, "their_presence", s.partner_their_presence);

    cJSON *cal = cJSON_AddObjectToObject(j, "calib");
    cJSON_AddBoolToObject(cal, "active", s.calibrating);
    cJSON_AddNumberToObject(cal, "progress", (int)(s.calib_progress * 100) / 100.0);
    cJSON_AddBoolToObject(cal, "calibrated", c.baseline > 0);
    return j;
}

/* ---------- handlers ---------- */

static esp_err_t h_index(httpd_req_t *req)
{
    httpd_resp_set_type(req, "text/html; charset=utf-8");
    return httpd_resp_sendstr(req, INDEX_HTML);
}

static esp_err_t h_status(httpd_req_t *req)
{
    wifi_info_t w;
    wifi_mgr_get_info(&w);
    ruview_state_t s;
    state_copy(&s);
    ruview_config_t c;
    config_get(&c);
    const esp_app_desc_t *app = esp_app_get_description();

    cJSON *j = cJSON_CreateObject();
    cJSON *d = cJSON_AddObjectToObject(j, "device");
    cJSON_AddStringToObject(d, "name", c.device_name);
    cJSON_AddStringToObject(d, "fw", app->version);
    cJSON_AddStringToObject(d, "idf", esp_get_idf_version());
    cJSON_AddStringToObject(d, "chip", "ESP32-C6");
    cJSON_AddStringToObject(d, "build", app->date);
    cJSON_AddNumberToObject(d, "uptime_s", (double)(esp_timer_get_time() / 1000000));
    cJSON_AddNumberToObject(d, "heap_free", esp_get_free_heap_size());
    cJSON_AddNumberToObject(d, "heap_min", esp_get_minimum_free_heap_size());
    cJSON_AddStringToObject(d, "reset_reason", reset_reason_str());

    cJSON *wj = cJSON_AddObjectToObject(j, "wifi");
    cJSON_AddBoolToObject(wj, "connected", w.sta_connected);
    cJSON_AddStringToObject(wj, "mode", w.mode);
    cJSON_AddStringToObject(wj, "ssid", w.ssid);
    cJSON_AddStringToObject(wj, "bssid", w.bssid);
    cJSON_AddNumberToObject(wj, "channel", w.channel);
    cJSON_AddNumberToObject(wj, "rssi", w.rssi);
    cJSON_AddStringToObject(wj, "ip", w.ip);
    cJSON_AddStringToObject(wj, "netmask", w.netmask);
    cJSON_AddStringToObject(wj, "gateway", w.gateway);
    cJSON_AddStringToObject(wj, "dns", w.dns);
    cJSON_AddStringToObject(wj, "mac", w.mac);
    cJSON_AddStringToObject(wj, "hostname", w.hostname);
    cJSON_AddStringToObject(wj, "ap_ssid", w.ap_ssid);
    cJSON_AddStringToObject(wj, "ap_ip", w.ap_ip);
    cJSON_AddNumberToObject(wj, "disconnects", w.disconnects);
    cJSON_AddStringToObject(wj, "phy", "802.11b/g/n HT20, 2.4 GHz");

    cJSON *n = cJSON_AddObjectToObject(j, "net");
    cJSON_AddNumberToObject(n, "gw_rtt_ms", (int)(s.gw_rtt_ms * 10) / 10.0);
    cJSON_AddNumberToObject(n, "gw_loss_pct", (int)(s.gw_loss_pct * 10) / 10.0);
    cJSON_AddBoolToObject(n, "internet", s.internet_ok);
    cJSON_AddNumberToObject(n, "internet_ms", s.internet_ms);
    cJSON_AddBoolToObject(n, "ntfy_ok", s.ntfy_ok);
    cJSON_AddStringToObject(n, "ntfy_err", s.ntfy_err);

    ota_info_t o;
    ota_get_info(&o);
    cJSON *u = cJSON_AddObjectToObject(j, "ota");
    cJSON_AddStringToObject(u, "state", o.state);
    cJSON_AddStringToObject(u, "latest", o.latest);
    cJSON_AddNumberToObject(u, "progress", o.progress);
    cJSON_AddStringToObject(u, "err", o.err);
    return send_json(req, j);
}

static esp_err_t h_config_get(httpd_req_t *req)
{
    ruview_config_t c;
    config_get(&c);
    return send_json(req, config_json(&c));
}

#define SET_NUM(key, field) do { cJSON *it = cJSON_GetObjectItem(in, key); \
        if (cJSON_IsNumber(it)) c.field = it->valuedouble; } while (0)
#define SET_BOOL(key, field) do { cJSON *it = cJSON_GetObjectItem(in, key); \
        if (cJSON_IsBool(it)) c.field = cJSON_IsTrue(it); } while (0)
#define SET_STR(key, field) do { cJSON *it = cJSON_GetObjectItem(in, key); \
        if (cJSON_IsString(it)) strlcpy(c.field, it->valuestring, sizeof(c.field)); } while (0)

static esp_err_t h_config_post(httpd_req_t *req)
{
    cJSON *in = read_json(req);
    if (!in) return httpd_resp_send_err(req, HTTPD_400_BAD_REQUEST, "JSON expected");
    ruview_config_t c, old;
    config_get(&c);
    old = c;
    SET_STR("device_name", device_name);
    SET_NUM("range_m", range_m);
    SET_NUM("sensitivity", sensitivity);
    SET_NUM("sample_rate_hz", sample_rate_hz);
    SET_NUM("tx_power_dbm", tx_power_dbm);
    SET_NUM("motion_hold_s", motion_hold_s);
    SET_BOOL("vitals_enabled", vitals_enabled);
    SET_BOOL("led_enabled", led_enabled);
    SET_NUM("led_brightness", led_brightness);
    SET_STR("ntfy_server", ntfy_server);
    SET_STR("ntfy_topic", ntfy_topic);
    SET_NUM("notify_cooldown_s", notify_cooldown_s);
    SET_BOOL("ina219_enabled", ina219_enabled);
    SET_NUM("ina219_sda", ina219_sda);
    SET_NUM("ina219_scl", ina219_scl);
    SET_NUM("ina219_shunt_ohm", ina219_shunt_ohm);
    SET_NUM("supply_voltage", supply_voltage);
    SET_BOOL("remote_enabled", remote_enabled);
    SET_BOOL("still_presence", still_presence);
    SET_NUM("still_hold_s", still_hold_s);
    SET_NUM("remote_interval_s", remote_interval_s);
    cJSON *pmj = cJSON_GetObjectItem(in, "partner_mac");
    if (cJSON_IsString(pmj)) {
        unsigned m[6];
        if (sscanf(pmj->valuestring, "%x:%x:%x:%x:%x:%x", &m[0], &m[1], &m[2], &m[3], &m[4], &m[5]) == 6) {
            for (int i = 0; i < 6; i++) c.partner_mac[i] = (uint8_t)m[i];
        } else {
            memset(c.partner_mac, 0, 6);
        }
    }
    cJSON_Delete(in);

    config_set(&c);
    config_get(&c);   /* clamped values */
    if (c.sample_rate_hz != old.sample_rate_hz) csi_set_rate(c.sample_rate_hz);
    if (c.tx_power_dbm != old.tx_power_dbm) wifi_mgr_apply_tx_power(c.tx_power_dbm);
    if (c.ina219_enabled != old.ina219_enabled || c.ina219_sda != old.ina219_sda ||
        c.ina219_scl != old.ina219_scl) power_reconfigure();
    if (memcmp(c.partner_mac, old.partner_mac, 6) != 0) partner_reconfigure();
    if (strcmp(c.ntfy_topic, old.ntfy_topic) || strcmp(c.device_name, old.device_name) ||
        c.remote_enabled != old.remote_enabled) netmon_status_now();
    return send_json(req, config_json(&c));
}

static esp_err_t h_scan(httpd_req_t *req)
{
    wifi_scan_entry_t *list = calloc(20, sizeof(wifi_scan_entry_t));
    if (!list) return httpd_resp_send_500(req);
    int n = wifi_mgr_scan(list, 20);
    cJSON *arr = cJSON_CreateArray();
    for (int i = 0; i < n; i++) {
        if (!list[i].ssid[0]) continue;
        cJSON *e = cJSON_CreateObject();
        cJSON_AddStringToObject(e, "ssid", list[i].ssid);
        cJSON_AddNumberToObject(e, "rssi", list[i].rssi);
        cJSON_AddNumberToObject(e, "channel", list[i].channel);
        cJSON_AddBoolToObject(e, "secure", list[i].secure);
        cJSON_AddItemToArray(arr, e);
    }
    free(list);
    return send_json(req, arr);
}

static esp_err_t h_wifi(httpd_req_t *req)
{
    cJSON *in = read_json(req);
    if (!in) return httpd_resp_send_err(req, HTTPD_400_BAD_REQUEST, "JSON expected");
    cJSON *ss = cJSON_GetObjectItem(in, "ssid");
    cJSON *pw = cJSON_GetObjectItem(in, "pass");
    if (!cJSON_IsString(ss) || !ss->valuestring[0]) {
        cJSON_Delete(in);
        return httpd_resp_send_err(req, HTTPD_400_BAD_REQUEST, "ssid missing");
    }
    wifi_mgr_set_credentials(ss->valuestring, cJSON_IsString(pw) ? pw->valuestring : "");
    cJSON_Delete(in);
    cJSON *r = cJSON_CreateObject();
    cJSON_AddBoolToObject(r, "ok", true);
    cJSON_AddStringToObject(r, "info", "Saved, restarting");
    schedule_restart();
    return send_json(req, r);
}

static esp_err_t h_command(httpd_req_t *req)
{
    cJSON *in = read_json(req);
    if (!in) return httpd_resp_send_err(req, HTTPD_400_BAD_REQUEST, "JSON expected");
    cJSON *cmd = cJSON_GetObjectItem(in, "cmd");
    cJSON *arg = cJSON_GetObjectItem(in, "seconds");
    int secs = cJSON_IsNumber(arg) ? arg->valueint : 0;
    const char *c = cJSON_IsString(cmd) ? cmd->valuestring : "";
    bool ok = true;
    const char *info = "";

    if (!strcmp(c, "restart"))                 { schedule_restart(); info = "Restarting"; }
    else if (!strcmp(c, "calibrate"))          { dsp_start_calibration(secs ? secs : 15); info = "Calibrating - leave the room"; }
    else if (!strcmp(c, "calibration_reset"))  { dsp_reset_calibration(); info = "Automatic noise floor"; }
    else if (!strcmp(c, "identify"))           { led_identify(secs ? secs : 5); info = "LED blinking"; }
    else if (!strcmp(c, "reset_energy"))       { power_reset_energy(); info = "Energy counter reset"; }
    else if (!strcmp(c, "test_notification"))  { netmon_test_notification(); info = "Test message sent"; }
    else if (!strcmp(c, "ota_check"))          { ota_check_now(); info = "Checking for updates"; }
    else if (!strcmp(c, "ota_install"))        { ok = ota_install(); info = ok ? "Installing update, restarting" : "No update downloaded yet"; }
    else if (!strcmp(c, "factory_reset"))      { config_factory_reset(); schedule_restart(); info = "Factory reset, restarting"; }
    else { ok = false; info = "Unknown command"; }
    cJSON_Delete(in);

    cJSON *r = cJSON_CreateObject();
    cJSON_AddBoolToObject(r, "ok", ok);
    cJSON_AddStringToObject(r, "info", info);
    return send_json(req, r);
}

static esp_err_t h_ws(httpd_req_t *req)
{
    if (req->method == HTTP_GET) {
        ESP_LOGI(TAG, "WebSocket client connected");
        return ESP_OK;
    }
    httpd_ws_frame_t f = { 0 };
    esp_err_t err = httpd_ws_recv_frame(req, &f, 0);
    if (err != ESP_OK) return err;
    if (f.len > 0 && f.len < 512) {
        uint8_t *buf = malloc(f.len + 1);
        if (!buf) return ESP_ERR_NO_MEM;
        f.payload = buf;
        err = httpd_ws_recv_frame(req, &f, f.len);
        free(buf);   /* client messages are currently ignored */
    }
    return err;
}

void web_broadcast_live(void)
{
    if (!s_server) return;
    size_t fds = 8;
    int list[8];
    if (httpd_get_client_list(s_server, &fds, list) != ESP_OK) return;
    bool any = false;
    for (size_t i = 0; i < fds; i++)
        if (httpd_ws_get_fd_info(s_server, list[i]) == HTTPD_WS_CLIENT_WEBSOCKET) any = true;
    if (!any) return;

    cJSON *j = live_json();
    char *txt = cJSON_PrintUnformatted(j);
    cJSON_Delete(j);
    if (!txt) return;
    httpd_ws_frame_t f = {
        .final = true,
        .type = HTTPD_WS_TYPE_TEXT,
        .payload = (uint8_t *)txt,
        .len = strlen(txt),
    };
    for (size_t i = 0; i < fds; i++) {
        if (httpd_ws_get_fd_info(s_server, list[i]) == HTTPD_WS_CLIENT_WEBSOCKET) {
            httpd_ws_send_frame_async(s_server, list[i], &f);
        }
    }
    free(txt);
}

void web_start(void)
{
    const esp_timer_create_args_t ta = { .callback = restart_cb, .name = "restart" };
    esp_timer_create(&ta, &s_restart_timer);

    httpd_config_t cfg = HTTPD_DEFAULT_CONFIG();
    cfg.max_uri_handlers = 12;
    cfg.max_open_sockets = 7;
    cfg.lru_purge_enable = true;
    cfg.stack_size = 8192;
    if (httpd_start(&s_server, &cfg) != ESP_OK) {
        ESP_LOGE(TAG, "HTTP server failed to start");
        return;
    }
    const httpd_uri_t uris[] = {
        { .uri = "/",            .method = HTTP_GET,  .handler = h_index },
        { .uri = "/api/status",  .method = HTTP_GET,  .handler = h_status },
        { .uri = "/api/config",  .method = HTTP_GET,  .handler = h_config_get },
        { .uri = "/api/config",  .method = HTTP_POST, .handler = h_config_post },
        { .uri = "/api/scan",    .method = HTTP_GET,  .handler = h_scan },
        { .uri = "/api/wifi",    .method = HTTP_POST, .handler = h_wifi },
        { .uri = "/api/command", .method = HTTP_POST, .handler = h_command },
        { .uri = "/ws",          .method = HTTP_GET,  .handler = h_ws, .is_websocket = true },
    };
    for (size_t i = 0; i < sizeof(uris) / sizeof(uris[0]); i++) httpd_register_uri_handler(s_server, &uris[i]);
    ESP_LOGI(TAG, "HTTP server running on port 80");
}
