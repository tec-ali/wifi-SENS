# wifi-SENS – RuView für ESP32-C6 + iOS-App

🇬🇧 [English version](README.md)

WLAN-Sensing nach dem RuView-Prinzip: Ein **ESP32-C6** misst die Kanalinformationen
(CSI) deines WLANs und erkennt daraus **Bewegung, Anwesenheit, Atemfrequenz** und
(experimentell) **Herzfrequenz**. Die **iOS-App** zeigt alles live an und steuert den Sensor.

```
firmware/   ESP-IDF-Projekt für den ESP32-C6
ios/        SwiftUI-App (XcodeGen-Projekt)
.github/    Automatischer Build von .ipa + Firmware
```

## Funktionen

| | App | Sensor |
|---|---|---|
| Herzschlag & Atmung pro Minute (mit Sicherheitsanzeige) | ✅ | Berechnung auf dem ESP |
| Einstellbare Reichweite (0,5–10 m) & Empfindlichkeit | ✅ | ✅ |
| Bewegungsanzeige: Status, Verlauf, CSI-Wasserfall, Ereignisliste | ✅ | |
| Benachrichtigung „Bewegung erkannt“ (App) | ✅ | |
| Push auch bei geschlossener App (über ntfy) | ✅ | ✅ |
| Steuerung: LED, Helligkeit, Sensor finden, Kalibrierung, Neustart, Reset | ✅ | ✅ |
| Netzwerk-Infos: SSID, Signal, Kanal, IP, Gateway, DNS, Ping, Paketverlust, Internet, öffentliche IP | ✅ | ✅ |
| Stromverbrauch: Leistung, Strom, Spannung, Energie, Hochrechnung | ✅ | geschätzt oder per INA219 gemessen |
| WLAN-Kopplung per Bluetooth (oder Setup-Hotspot) | ✅ | ✅ |
| Mehrere Sensoren (z. B. „Oben“ und „Unten“) mit Haus-Übersicht | ✅ | |
| Fernzugriff: Bewegung & Werte auch unterwegs sehen | ✅ | sendet Status über ntfy |
| Animierte Übersicht, Menü, Karten verschieben/ausblenden | ✅ | |
| 3D-Live-Ansicht & Kopplung zweier Sensoren (ESP-NOW) | ✅ | ✅ |
| App auf Deutsch oder Englisch (*Einstellungen → Sprache*) | ✅ | Push-Nachrichten immer auf Englisch |
| Anwesenheit auch bei still sitzenden/schlafenden Personen (*Steuerung → Anwesenheit*) | ✅ | nutzt feinste Bewegungen und Atmung |
| Firmware-Updates über WLAN aus den GitHub-Releases (*Einstellungen → Firmware-Update*) | ✅ | ein Tipp zum Installieren, automatisches Zurücksetzen bei Fehlern |
| Einführung beim ersten Start | ✅ | |

## 1. Dateien holen

**Releases** (rechts auf der Repo-Seite) → neueste Version. Dort liegen:
`RuView.ipa`, `ruview-c6-full.bin`, `flash.bat`, `flash.sh`, `Anleitung.md` (Deutsch), `Guide.md` (Englisch) und Einzeldateien.

Jeder Push baut außerdem automatisch (Repo → **Actions** → „Build RuView“ → **Artifacts**).
Ein neues Release entsteht mit einem Tag: `git tag v1.4.0 && git push origin v1.4.0`.

## 2. Firmware auf den ESP32-C6 flashen

**Am einfachsten im Browser (Chrome/Edge):** <https://espressif.github.io/esptool-js/>
→ *Connect* → Datei `ruview-c6-full.bin` an Adresse **0x0** → *Program*.

**Oder mit dem Skript aus dem Release:** `flash.bat` (Windows) bzw. `./flash.sh` (Mac/Linux),
neben `ruview-c6-full.bin` legen und starten (Python 3 muss installiert sein).

**Oder per Kommandozeile:**

```bash
pip install esptool
esptool.py --chip esp32c6 -b 460800 write_flash 0x0 ruview-c6-full.bin
```

**Oder selbst bauen** (ESP-IDF ≥ 5.2):

```bash
cd firmware
idf.py set-target esp32c6
idf.py build flash monitor
```

Optional kann man in `idf.py menuconfig` → *RuView C6* ein Standard-WLAN fest
eintragen und den LED-GPIO ändern (Standard: GPIO 8 = RGB-LED auf dem DevKitC-1).

## 3. IPA aufs iPhone installieren

Die `.ipa` ist **unsigniert**. Signiere sie beim Installieren mit deiner Apple-ID:

- **Sideloadly** (Windows/Mac) oder **AltStore**: `RuView.ipa` auswählen, Apple-ID eingeben, installieren.
- Mit kostenloser Apple-ID muss die App alle 7 Tage neu signiert werden
  (AltStore macht das automatisch). Mit bezahltem Entwicklerkonto gilt sie 1 Jahr.
- Danach auf dem iPhone: *Einstellungen → Allgemein → VPN & Geräteverwaltung* → Entwickler vertrauen.
- Ab iOS 16: *Einstellungen → Datenschutz & Sicherheit → Entwicklermodus* aktivieren.

Alternativ mit Xcode auf einem Mac: `brew install xcodegen && cd ios && xcodegen generate`,
`RuView.xcodeproj` öffnen, eigenes Team auswählen, auf das iPhone ausführen.

## 4. Einrichtung (Kopplung mit deinem WLAN)

**Per Bluetooth (empfohlen):**

1. ESP32-C6 mit Strom versorgen (die LED blinkt blau).
2. App öffnen → **Neuen Sensor per Bluetooth koppeln** → Bluetooth erlauben → Sensor `RuView-XXXX` antippen.
3. Die App zeigt die WLAN-Netze, die der Sensor sieht → dein **2,4-GHz**-WLAN wählen → Passwort → **Verbinden**.
4. Der Sensor verbindet sich und meldet seine IP → **Sensor verwenden**. Fertig.
5. Den Zugriff auf das lokale Netzwerk und die Mitteilungen erlauben.
6. **Raum verlassen** → *Steuerung → Leeren Raum kalibrieren*.

Bluetooth ist aus Sicherheitsgründen nur **in den ersten 5 Minuten nach dem Einschalten** und im
Setup-Modus aktiv. Zum erneuten Koppeln (z. B. bei einem neuen Router) den Sensor kurz vom Strom trennen.

**Alternativ über den Setup-Hotspot:** iPhone mit `RuView-Setup-XXXX` (Passwort `ruview1234`) verbinden →
App → *Setup-Hotspot (192.168.4.1) einrichten* oder im Browser `http://192.168.4.1` öffnen.

## Aufstellung & Tipps

- Der Sensor nutzt die Ping-Antworten deines Routers. Am besten liegt der überwachte Bereich
  **zwischen Router und Sensor**.
- Für Atmung und Herzschlag sollte die Person **ruhig sitzen oder liegen**, 0,5–2 m vom Sensor entfernt.
  Bei Bewegung werden die Vitalwerte pausiert.
- **Reichweite** und **Empfindlichkeit** bestimmen die Auslöseschwelle. Bei vielen Fehlalarmen beide
  senken und neu kalibrieren.
- Ventilatoren, Vorhänge im Luftzug oder Haustiere erzeugen ebenfalls Bewegung.

## Mehrere Sensoren & Fernzugriff

- Weitere Sensoren über **Menü (☰) → Sensoren & Fernzugriff → Sensor hinzufügen**. Den Namen
  (z. B. „Oben“) stellst du dort ein. Oben in jedem Tab wechselst du zwischen den Sensoren,
  die Karte **Zuhause** zeigt alle gleichzeitig.
- **Fernzugriff einrichten** (einmal, im Heimnetz): Menü → *Sensoren & Fernzugriff* → *Fernzugriff einrichten*.
  Die App erzeugt ein geheimes Thema und überträgt es auf alle Sensoren. Diese senden ihren
  Status dann bei Bewegung und alle 10 Minuten an `ntfy.sh/<thema>-status`. Unterwegs liest die App
  ihn von dort. Oben steht dann „Fernzugriff · Stand: vor X Min“.
- Steuern (LED, Kalibrieren, Einstellungen) geht nur im Heimnetz.

## 3D-Ansicht & Sensoren koppeln (ab 1.3)

- **3D-Live-Ansicht** (Übersicht → Karte *3D-Live-Ansicht* oder Menü ☰): Der Raum wird in 3D gezeigt und lässt sich
  mit den Fingern drehen und zoomen. Die Figur wird aus echten Messwerten gesteuert:
  - Sie leuchtet, wenn jemand anwesend ist, sonst erscheint sie als „Geist“.
  - Sie geht, wenn Bewegung erkannt wird.
  - Ihre Farbe zeigt die Bewegungsstärke.
  - Ihr Brustkorb hebt sich im gemessenen Atemrhythmus.

  Ein ESP32 kann **keine echte Körperhaltung** erkennen. Die Figur ist deshalb eine Darstellung.
- **Sensoren koppeln** (Menü → *Sensoren koppeln*): Zwei Sensoren senden sich über ESP-NOW etwa 25 Pakete pro Sekunde.
  Jeder Sensor misst daran zusätzlich die CSI-Strecke zum anderen Sensor. Bewegung zählt, wenn eine der beiden
  Strecken anschlägt; für die Vitalwerte wird die bessere Strecke genommen.
  - Am genauesten ist es, wenn beide Sensoren **im selben Raum an gegenüberliegenden Seiten** stehen.
  - Beide müssen im selben 2,4-GHz-WLAN sein, also auf demselben Kanal funken.
  - Nach dem Koppeln den leeren Raum kalibrieren.

## Dauerhaft „Bewegung“? (ab 1.3.1)

Im Tab *Bewegung* zeigt die Karte **Messdetails** den aktuellen Messwert und die Auslöse-Schwelle. Im leeren Raum liegt der Messwert bei etwa 1,0×.
Meldet ein Sensor 3 Minuten ununterbrochen Bewegung, kalibriert er sich automatisch neu.

## Benachrichtigungen bei geschlossener App

iOS beendet Hintergrundverbindungen nach kurzer Zeit, und echte Push-Mitteilungen bräuchten einen
kostenpflichtigen Apple-Push-Server. Deshalb kann der Sensor selbst über **[ntfy](https://ntfy.sh)**
pushen:

1. App **ntfy** aus dem App Store installieren und ein Thema abonnieren, z. B. `ruview-a8f3k2`.
2. In RuView → *Einstellungen → Push (ntfy)* dasselbe Thema eintragen → speichern → *Push-Test senden*.

## Stromverbrauch

Ohne Zusatzhardware **schätzt** die Firmware den Verbrauch aus Funkaktivität, Sendeleistung und LED
(typisch ca. 0,4–0,5 W an 5 V). Für **echte Messwerte** ein **INA219-Modul** anschließen:

| INA219 | ESP32-C6 |
|---|---|
| VCC | 3V3 |
| GND | GND |
| SDA | GPIO 6 (einstellbar) |
| SCL | GPIO 7 (einstellbar) |
| VIN+ / VIN− | in die Versorgungsleitung des Sensors |

Dann in der App *Einstellungen → Strommessung → INA219 verwenden* aktivieren.

## Sensor-API

| Methode | Pfad | Beschreibung |
|---|---|---|
| GET | `/` | Setup-/Statusseite |
| GET | `/api/status` | Gerät, WLAN, Netzqualität |
| GET/POST | `/api/config` | Einstellungen lesen/ändern (JSON, teilweise) |
| GET | `/api/scan` | WLAN-Netze in der Nähe |
| POST | `/api/wifi` | `{"ssid":"…","pass":"…"}` → speichern + Neustart |
| POST | `/api/command` | `{"cmd":"calibrate","seconds":15}` · `calibration_reset` · `identify` · `restart` · `reset_energy` · `test_notification` · `factory_reset` |
| WS | `/ws` | Live-Daten 2×/s |

## Wichtiger Hinweis

Die Bewegungs- und Atemerkennung per WLAN-CSI funktioniert mit einem einzelnen ESP32 gut.
Die **Herzfrequenz** aus WLAN-Amplituden ist **experimentell**: Sie gelingt nur bei ruhiger Person
nahe am Sensor, und die App zeigt sie nur bei ausreichender Signalsicherheit an.
**Das ist kein Medizinprodukt.**

## Credits

Entwickelt von **[tec-ali](https://github.com/tec-ali)** · [tecali.de](https://tecali.de)

## Lizenz

[MIT](LICENSE) © 2026 tec-ali – du darfst den Code frei nutzen, ändern und weitergeben, solange der Copyright-Hinweis erhalten bleibt.
