#!/usr/bin/env bash
# Flash the RuView C6 firmware (macOS / Linux)
# Usage: ./flash.sh [PORT]   e.g. ./flash.sh /dev/cu.usbmodem1101
set -e
DIR="$(cd "$(dirname "$0")" && pwd)"
BIN="$DIR/ruview-c6-full.bin"
[ -f "$BIN" ] || { echo "ruview-c6-full.bin not found (it must be next to this script)"; exit 1; }
if ! python3 -m esptool version >/dev/null 2>&1; then
  echo "Installing esptool ..."
  python3 -m pip install --user esptool
fi
PORT_ARG=()
[ -n "$1" ] && PORT_ARG=(--port "$1")
python3 -m esptool --chip esp32c6 "${PORT_ARG[@]}" -b 460800 write_flash 0x0 "$BIN"
echo "Done! The sensor restarts. Now choose 'Pair via Bluetooth' in the RuView app."
