#!/usr/bin/env bash
# RuView C6 Firmware flashen (macOS / Linux)
# Benutzung: ./flash.sh [PORT]   z. B. ./flash.sh /dev/cu.usbmodem1101
set -e
DIR="$(cd "$(dirname "$0")" && pwd)"
BIN="$DIR/ruview-c6-full.bin"
[ -f "$BIN" ] || { echo "ruview-c6-full.bin nicht gefunden (muss neben diesem Skript liegen)"; exit 1; }
if ! python3 -m esptool version >/dev/null 2>&1; then
  echo "Installiere esptool ..."
  python3 -m pip install --user esptool
fi
PORT_ARG=()
[ -n "$1" ] && PORT_ARG=(--port "$1")
python3 -m esptool --chip esp32c6 "${PORT_ARG[@]}" -b 460800 write_flash 0x0 "$BIN"
echo "Fertig! Der Sensor startet neu. Jetzt in der RuView-App 'Per Bluetooth koppeln' waehlen."
