@echo off
REM RuView C6 Firmware flashen (Windows)
REM Benutzung: flash.bat [PORT]   z. B. flash.bat COM5
cd /d "%~dp0"
if not exist ruview-c6-full.bin (
  echo ruview-c6-full.bin nicht gefunden - muss neben diesem Skript liegen.
  pause
  exit /b 1
)
python -m esptool version >nul 2>&1
if errorlevel 1 (
  echo Installiere esptool ...
  python -m pip install esptool
)
if "%~1"=="" (
  python -m esptool --chip esp32c6 -b 460800 write_flash 0x0 ruview-c6-full.bin
) else (
  python -m esptool --chip esp32c6 --port %1 -b 460800 write_flash 0x0 ruview-c6-full.bin
)
echo.
echo Fertig! Jetzt in der RuView-App "Per Bluetooth koppeln" waehlen.
pause
