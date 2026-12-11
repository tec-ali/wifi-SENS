#pragma once
/*
 * Kopplung zweier RuView-Sensoren ueber ESP-NOW.
 * Jeder Sensor sendet ~25 Pakete/s an den Partner. Der Partner misst die CSI
 * dieser Pakete -> zusaetzliche Messstrecke direkt zwischen den Sensoren.
 * Die Pakete tragen ausserdem den eigenen Bewegungsstatus.
 */
void partner_start(void);     /* nach WLAN-Verbindung; liest partner_mac aus der Konfig */
void partner_stop(void);
void partner_reconfigure(void);
