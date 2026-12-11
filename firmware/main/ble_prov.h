#pragma once
/*
 * WiFi provisioning over Bluetooth LE (NimBLE).
 * Active in setup mode and during the first 5 minutes after every boot.
 *
 * Service   7a3e0001-5e1b-4c5a-9f2d-52557669657e
 *  0002  ctrl     write   {"cmd":"scan"} | {"cmd":"connect","ssid":"..","pass":".."}
 *  0003  status   read/notify {"state":"idle|scanning|scanned|connecting|connected|failed",
 *                              "ip","ssid","msg","name","fw"}
 *  0004  networks read    [{"s":ssid,"r":rssi,"e":0|1}, ...]
 */
void ble_prov_start(void);
