# wifi-SENS – RuView for ESP32-C6 + iOS app

🇩🇪 [Deutsche Version](README.de.md)

WiFi sensing based on the RuView idea: an **ESP32-C6** measures the channel state information
(CSI) of your WiFi and uses it to detect **motion, presence, breathing rate** and
(experimentally) **heart rate**. The **iOS app** shows everything live and controls the sensor.

```
firmware/   ESP-IDF project for the ESP32-C6
ios/        SwiftUI app (XcodeGen project)
.github/    Automatic build of the .ipa + firmware
tools/      Flash scripts
```

## Features

| | App | Sensor |
|---|---|---|
| Heart rate & breaths per minute (with confidence) | ✅ | computed on the ESP |
| Adjustable range (0.5–10 m) & sensitivity | ✅ | ✅ |
| Motion: status, history, CSI waterfall, event list, measurement details | ✅ | |
| "Motion detected" notification (app) | ✅ | |
| Push even when the app is closed (via ntfy) | ✅ | ✅ |
| Control: LED, brightness, find sensor, calibration, restart, reset | ✅ | ✅ |
| Network info: SSID, signal, channel, IP, gateway, DNS, ping, packet loss, internet, public IP | ✅ | ✅ |
| Power: power, current, voltage, energy, daily projection | ✅ | estimated or measured with an INA219 |
| WiFi setup via Bluetooth (or setup hotspot) | ✅ | ✅ |
| Multiple sensors (e.g. "Upstairs" and "Downstairs") with a house overview | ✅ | |
| Remote access: see motion and values while away | ✅ | sends status via ntfy |
| Animated overview, menu, reorder/hide cards | ✅ | |
| 3D live view & pairing of two sensors (ESP-NOW) | ✅ | ✅ |
| App in English or German (*Settings → Language*) | ✅ | push notifications are always in English |
| Presence of people who sit or sleep still (*Control → Presence*) | ✅ | uses tiny movements and breathing |
| Firmware updates over WiFi from GitHub releases (*Settings → Firmware update*) | ✅ | one tap to install, automatic rollback |
| Welcome tour on first launch | ✅ | |

## 1. Get the files

**Releases** (right side of the repo page) → latest version. It contains
`RuView.ipa`, `ruview-c6-full.bin`, `flash.bat`, `flash.sh`, `Guide.md` (English), `Anleitung.md` (German) and the individual binaries.

Every push is also built automatically (repo → **Actions** → "Build RuView" → **Artifacts**).
A new release is created by a tag: `git tag v1.4.0 && git push origin v1.4.0`.

## 2. Flash the firmware to the ESP32-C6

**Easiest in the browser (Chrome/Edge):** <https://espressif.github.io/esptool-js/>
→ *Connect* → file `ruview-c6-full.bin` at address **0x0** → *Program*.

**Or with the script from the release:** put `flash.bat` (Windows) or `./flash.sh` (Mac/Linux)
next to `ruview-c6-full.bin` and run it (Python 3 required).

**Or on the command line:**

```bash
pip install esptool
esptool.py --chip esp32c6 -b 460800 write_flash 0x0 ruview-c6-full.bin
```

**Or build it yourself** (ESP-IDF ≥ 5.2):

```bash
cd firmware
idf.py set-target esp32c6
idf.py build flash monitor
```

Optionally, `idf.py menuconfig` → *RuView C6* lets you hard-code a default WiFi
and change the LED GPIO (default: GPIO 8 = RGB LED on the DevKitC-1).

## 3. Install the IPA on your iPhone

The `.ipa` is **unsigned**. Sign it with your Apple ID while installing:

- **Sideloadly** (Windows/Mac) or **AltStore**: choose `RuView.ipa`, enter your Apple ID, install.
- With a free Apple ID the app has to be re-signed every 7 days
  (AltStore does this automatically). With a paid developer account it lasts 1 year.
- Then on the iPhone: *Settings → General → VPN & Device Management* → trust the developer.
- iOS 16 and later: enable *Settings → Privacy & Security → Developer Mode*.

Alternatively with Xcode on a Mac: `brew install xcodegen && cd ios && xcodegen generate`,
open `RuView.xcodeproj`, select your team, run on the iPhone.

## 4. Setup (connecting to your WiFi)

**Via Bluetooth (recommended):**

1. Power the ESP32-C6 (the LED blinks blue).
2. Open the app → **Pair a new sensor via Bluetooth** → allow Bluetooth → tap the sensor `RuView-XXXX`.
3. The app lists the WiFi networks the sensor can see → choose your **2.4 GHz** WiFi → password → **Connect**.
4. The sensor connects and reports its IP → **Use sensor**. Done.
5. Allow local network access and notifications.
6. **Leave the room** → *Control → Calibrate empty room*.

For security, Bluetooth is only active **during the first 5 minutes after power-on** and in
setup mode. To pair again (e.g. with a new router), unplug the sensor briefly.

**Alternatively via the setup hotspot:** connect the iPhone to `RuView-Setup-XXXX` (password `ruview1234`) →
app → *Set up via setup hotspot (192.168.4.1)*, or open `http://192.168.4.1` in a browser.

## Placement & tips

- The sensor uses your router's ping replies. Ideally the monitored area is
  **between the router and the sensor**.
- For breathing and heart rate, the person should **sit or lie still**, 0.5–2 m from the sensor.
  Vitals are paused while there is motion.
- **Range** and **sensitivity** set the trigger threshold. If you get many false alarms, lower both
  and recalibrate.
- Fans, curtains in a draft or pets also create motion.

## Constant "motion"? (since 1.3.1)

On the *Motion* tab, the **Measurement details** card shows the current reading and the trigger threshold
(about 1.0× in an empty room). If a sensor reports motion continuously for 3 minutes, it recalibrates itself automatically.

## Multiple sensors & remote access

- Add more sensors via **Menu (☰) → Sensors & remote access → Add sensor**. You set the name
  (e.g. "Upstairs") there. At the top of every tab you can switch between sensors;
  the **Home** card shows all of them at once.
- **Set up remote access** (once, on your home network): Menu → *Sensors & remote access* → *Set up remote access*.
  The app creates a secret topic and sends it to all sensors. They then send their status on motion
  and every 10 minutes to `ntfy.sh/<topic>-status`. While you are away, the app reads it from there and shows
  "Remote access · Updated X min ago".
- Control (LED, calibration, settings) only works on your home network.

## 3D view & pairing sensors (since 1.3)

- **3D live view** (Overview → *3D live view* card, or Menu ☰): the room is shown in 3D and can be
  rotated and zoomed with your fingers. The figure is driven by real measurements:
  - it glows when someone is present, otherwise it appears as a "ghost";
  - it walks when motion is detected;
  - its color shows the motion level;
  - its chest rises with the measured breathing rhythm.

  An ESP32 **cannot detect a real body pose**, so the figure is a visualization.
- **Pair sensors** (Menu → *Pair sensors*): two sensors send each other about 25 packets per second via ESP-NOW.
  Each sensor additionally measures the CSI link to the other sensor. Motion counts if either link
  fires; vitals come from the better link.
  - Best accuracy when both sensors are **in the same room, on opposite sides**.
  - Both must be on the same 2.4 GHz WiFi, i.e. on the same channel.
  - After pairing, calibrate the empty room.

## Language

*Settings → Language*: **System**, **English** or **Deutsch**. The switch applies immediately. The app also
tells the sensors (firmware 1.4+), so ntfy push messages and status texts use the same language.

## Notifications while the app is closed

iOS ends background connections after a short time, and real push notifications would need a
paid Apple push server. That's why the sensor itself can push via **[ntfy](https://ntfy.sh)**:

1. Install the **ntfy** app from the App Store and subscribe to a topic, e.g. `ruview-a8f3k2`.
2. In RuView → *Settings → Push (ntfy)* enter the same topic → save → *Send push test*.

## Power consumption

Without extra hardware the firmware **estimates** consumption from radio activity, transmit power and LED
(typically about 0.4–0.5 W at 5 V). For **real measurements** connect an **INA219 module**:

| INA219 | ESP32-C6 |
|---|---|
| VCC | 3V3 |
| GND | GND |
| SDA | GPIO 6 (configurable) |
| SCL | GPIO 7 (configurable) |
| VIN+ / VIN− | in the sensor's supply line |

Then enable *Settings → Power measurement → Use INA219 power meter* in the app.

## Sensor API

| Method | Path | Description |
|---|---|---|
| GET | `/` | setup/status page |
| GET | `/api/status` | device, WiFi, network quality |
| GET/POST | `/api/config` | read/change settings (JSON, partial) |
| GET | `/api/scan` | nearby WiFi networks |
| POST | `/api/wifi` | `{"ssid":"…","pass":"…"}` → save + restart |
| POST | `/api/command` | `{"cmd":"calibrate","seconds":15}` · `calibration_reset` · `identify` · `restart` · `reset_energy` · `test_notification` · `factory_reset` |
| WS | `/ws` | live data twice per second |

## Important

Motion and breathing detection via WiFi CSI works well with a single ESP32.
**Heart rate** from WiFi amplitudes is **experimental**: it only works with a person sitting still
close to the sensor, and the app only shows it when the signal confidence is high enough.
**This is not a medical device.**

## Credits

Created by **[tec-ali](https://github.com/tec-ali)** · [tecali.de](https://tecali.de)

## License

[MIT](LICENSE) © 2026 tec-ali
