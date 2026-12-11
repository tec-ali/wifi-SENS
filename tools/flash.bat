@echo off
REM Flash the RuView C6 firmware (Windows)
REM Usage: flash.bat [PORT]   e.g. flash.bat COM5
cd /d "%~dp0"
if not exist ruview-c6-full.bin (
  echo ruview-c6-full.bin not found - it must be next to this script.
  pause
  exit /b 1
)
python -m esptool version >nul 2>&1
if errorlevel 1 (
  echo Installing esptool ...
  python -m pip install esptool
)
if "%~1"=="" (
  python -m esptool --chip esp32c6 -b 460800 write_flash 0x0 ruview-c6-full.bin
) else (
  python -m esptool --chip esp32c6 --port %1 -b 460800 write_flash 0x0 ruview-c6-full.bin
)
echo.
echo Done! Now choose "Pair via Bluetooth" in the RuView app.
pause
