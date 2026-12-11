## RuView – WLAN-Sensing mit ESP32-C6 + iOS-App

### Dateien

| Datei | Wofür |
|---|---|
| **RuView.ipa** | iOS-App (unsigniert, z. B. mit Sideloadly/AltStore installieren) |
| **ruview-c6-full.bin** | Komplette Firmware – an Adresse **0x0** flashen |
| **flash.bat** / **flash.sh** | Flash-Skripte für Windows bzw. macOS/Linux (neben `ruview-c6-full.bin` legen) |
| **Anleitung.md** | Vollständige Anleitung |
| ruview-c6-app.bin, bootloader.bin, partition-table.bin, flash_args | Einzeldateien für Profis (`esptool … @flash_args`) |

### Schnellstart

1. **Firmware flashen:** Im Browser unter https://espressif.github.io/esptool-js/ → *Connect* → `ruview-c6-full.bin` an **0x0** → *Program*.
   Alternativ `flash.bat` (Windows) bzw. `./flash.sh` (Mac/Linux).
2. **App installieren:** `RuView.ipa` mit Sideloadly oder AltStore und deiner Apple-ID aufs iPhone laden.
3. **Koppeln:** App öffnen → **Neuen Sensor per Bluetooth koppeln** → Sensor wählen → WLAN wählen → Passwort → *Verbinden*.
4. **Kalibrieren:** Raum verlassen → *Steuerung → Leeren Raum kalibrieren*.

### Neu in 1.3.1
- **Keine Dauer-Bewegung mehr:** Meldet ein Sensor drei Minuten lang ununterbrochen Bewegung, kalibriert er sich automatisch neu. Auslöser für so etwas sind z. B. ein verstellter Router oder ein Ventilator.
- Das Grundrauschen passt sich schneller an.
- Neue Karte *Messdetails* im Bewegungs-Tab: zeigt Messwert, Schwelle und Kalibrierung und hat einen Kalibrieren-Knopf.
- Übersicht: Die Vitalwerte-Kacheln sind jetzt gleich hoch, der Radar wird nicht mehr abgeschnitten, und die Figur geht natürlicher.

### Neu in 1.3.0
- **3D-Live-Ansicht:** Raum in 3D mit leuchtender Figur, Funkwellen der Sensoren und Bodenkacheln aus den CSI-Daten.
  Die Figur zeigt echte Messwerte (Anwesenheit, Bewegungsstärke, Atemrhythmus), aber keine echte Körperhaltung.
- **Zwei Sensoren koppeln (ESP-NOW):** Die Sensoren funken sich direkt an. Das ergibt eine zweite Messstrecke
  und damit genauere Bewegungs- und Atemerkennung. Mit beiden Sensoren lässt sich grob schätzen, auf welcher Raumseite jemand ist.
- Menü → *Sensoren koppeln*. Danach beide Sensoren im leeren Raum kalibrieren.
- **Wichtig:** Beide Sensoren brauchen Firmware 1.3.0.

### Neu in 1.2.0
- Mehrere Sensoren, Fernzugriff über ntfy, Animationen, Menü und frei anordenbare Übersicht

### Neu in 1.1.0
- WLAN-Kopplung per **Bluetooth** direkt aus der App (kein Hotspot-Wechsel mehr nötig)
- Sensor verbindet sich sofort mit dem neuen WLAN und meldet seine IP an die App
- Release enthält Flash-Skripte und Anleitung

### Funktionen
Herzschlag (experimentell) und Atmung pro Minute · einstellbare Reichweite und Empfindlichkeit ·
Bewegungsanzeige mit Verlauf, CSI-Wasserfall und Ereignisliste · Benachrichtigung „Bewegung erkannt“ ·
Push bei geschlossener App über ntfy · LED-Steuerung, Kalibrierung, Neustart · Netzwerk- und
Internet-Infos · Stromverbrauch (geschätzt oder per INA219 gemessen)

> Hinweis: Die Herzfrequenz aus WLAN-Signalen ist experimentell. Das ist kein Medizinprodukt.
