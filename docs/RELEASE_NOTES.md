## RuView – WiFi sensing with ESP32-C6 + iOS app

🇩🇪 Deutsche Anleitung: **Anleitung.md** · 🇬🇧 English guide: **Guide.md**

### Files

| File | Purpose |
|---|---|
| **RuView.ipa** | iOS app (unsigned, install e.g. with Sideloadly/AltStore) |
| **ruview-c6-full.bin** | Complete firmware – flash at address **0x0** |
| **flash.bat** / **flash.sh** | Flash scripts for Windows / macOS & Linux (put next to `ruview-c6-full.bin`) |
| **Guide.md** / **Anleitung.md** | Full guide in English / German |
| ruview-c6-app.bin | Firmware update file – the sensor downloads it itself (*Settings → Firmware update*) |
| bootloader.bin, partition-table.bin, ota_data_initial.bin, flash_args | Individual files for experts (`esptool … @flash_args`) |

### Quick start

1. **Flash the firmware:** in the browser at https://espressif.github.io/esptool-js/ → *Connect* → `ruview-c6-full.bin` at **0x0** → *Program*.
   Or run `flash.bat` (Windows) / `./flash.sh` (Mac/Linux).
2. **Install the app:** load `RuView.ipa` onto your iPhone with Sideloadly or AltStore and your Apple ID.
3. **Pair:** open the app → **Pair a new sensor via Bluetooth** → choose the sensor → choose WiFi → password → *Connect*.
4. **Calibrate:** leave the room → *Control → Calibrate empty room*.

### Updating an existing sensor

**From 1.6.0 on the sensor updates itself:** it checks GitHub every 6 hours, downloads a new release in the background and the app shows **Install update**. Settings are kept. If the new firmware does not start properly, the sensor automatically goes back to the previous one.

**Release tags must match the firmware version** (e.g. tag `v1.6.1` for firmware 1.6.1).

**Once, when coming from 1.5.0 or older:** flash `ruview-c6-full.bin` at **0x0** (the flash layout changed). This resets the sensor; pair it again via Bluetooth.

### New in 1.9.0

- **Range control like the iPhone flashlight** (*Control → Range & sensitivity*): swipe up/down to change the radius (0.5–10 m), left/right for the sensitivity, with haptic steps and live preview of what the sensor sees
- More precise heart rate: it is taken from the subcarriers that also show breathing clearly (where the chest is). In simulations with strong noise this doubles the share of correct values (within 5 /min)

### New in 1.8.0

- Breathing and heart rate rewritten:
  - first value after about 10–15 s of sitting still (was 26 s or more)
  - only data recorded after the last motion is used
  - finer frequency grid and slow-drift removal
  - subcarriers that clearly show the rhythm count more
  - the shown value is the median of the last results, so single wrong readings no longer make it jump
- In simulations heart rate is right (within 5 /min) about 3–4× more often than before. Heart rate over WiFi stays experimental.
- Vitals are updated every second

### New in 1.7.0

- New switch **Detect people who are not moving** (*Control → Presence*): the sensor also uses tiny movements and the breathing rhythm, so people who sit, read or sleep stay "present"
- Adjustable how long presence is kept after the last sign (1–60 min, default 5)
- Overview shows why someone counts as present ("breathing detected" / "tiny movements")
- Comes to existing sensors via the firmware update in the app

### New in 1.6.1

- iOS app builds correctly again (the 1.5.0 and 1.6.0 IPA files were broken)
- The sensor ignores a release whose firmware is not newer than the installed one

### New in 1.6.0

- Firmware updates over WiFi: the sensor finds new GitHub releases, downloads them and installs them when you tap **Install update** in the app
- Automatic rollback if a new firmware fails to start
- One-time full flash needed (new flash layout with two firmware slots)

### New in 1.5.0

- Firmware about 16 % smaller (1.47 MB → 1.23 MB): optimized for size, IPv4 only, no more language switching on the sensor
- Push notifications are always in English; the app still shows everything in German or English
- Status messages from the sensor (Bluetooth setup, commands, last restart) are translated in the app

### New in 1.4.4

- Far fewer ntfy messages: status for remote access every 30 min by default, motion/clear status at most every 10 min, alert cooldown 5 min by default. ntfy.sh allows about 250 messages per day per internet connection
- On "HTTP 429" (limit reached) the sensor pauses status uploads for an hour so motion alerts still get through
- Missing ntfy topic is shown as a push error
- App: a reset sensor that is paired again gets the last ntfy topic automatically, so push keeps working after every update

### New in 1.4.3

- Push via ntfy: TLS now needs much less memory, uses the full certificate bundle and is more reliable
- Network tab shows the exact push error if sending fails
- App restores the ntfy topic and remote access after a full flash

### New in 1.4.0
- **English & German:** the whole app is now in English, with an in-app switch (*Settings → Language*: System / English / Deutsch).
- The sensors follow the app language for push messages, status texts and the setup page messages (firmware 1.4).
- Repository, code comments and guide are now in English; the German guide is kept as `Anleitung.md`.
- **Introduction:** a short welcome tour on first launch (language choice, how it works, features). You can open it again under *Settings → Help → Show introduction*.
- **Credits:** *Settings → Credits* – made by tec-ali, with links to tecali.de and GitHub.

### New in 1.3.1
- **No more constant motion:** if a sensor reports motion continuously for 3 minutes, it recalibrates itself automatically (e.g. after the router was moved or because of a fan).
- The noise floor adapts faster.
- New **Measurement details** card on the Motion tab: reading vs. threshold, calibration state and a calibrate button.
- Overview: vitals tiles aligned, radar no longer clipped, more natural walking figure.

### New in 1.3.0
- **3D live view** with a glowing figure driven by real measurements (presence, motion level, breathing rhythm), sensor radio waves and floor tiles from CSI data. It is a visualization, not real pose detection.
- **Pairing two sensors (ESP-NOW)** for an extra measurement link and more accurate motion and breathing detection.

### New in 1.2.0
- Multiple sensors, remote access via ntfy, animations, menu and a rearrangeable overview.

### New in 1.1.0
- WiFi setup via **Bluetooth** directly from the app.

### Features
Heart rate (experimental) and breaths per minute · adjustable range and sensitivity ·
motion view with history, CSI waterfall and event list · "Motion detected" notifications ·
push while the app is closed via ntfy · LED control, calibration, restart · network and
internet info · power consumption (estimated or measured with an INA219)

---
Created by **[tec-ali](https://github.com/tec-ali)** · [tecali.de](https://tecali.de)
