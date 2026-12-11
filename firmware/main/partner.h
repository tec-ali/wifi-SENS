#pragma once
/*
 * Pairing of two RuView sensors via ESP-NOW.
 * Each sensor sends ~25 packets/s to its partner. The partner measures the CSI
 * of these packets -> an extra measurement link directly between the sensors.
 * The packets also carry the sender's own motion state.
 */
void partner_start(void);     /* after WiFi connects; reads partner_mac from the config */
void partner_stop(void);
void partner_reconfigure(void);
