#!/bin/bash
DIR="$(cd "$(dirname "$0")" && pwd)"
sudo bash "$DIR/uninstall.sh" > /roms/aic8800-uninstall.log 2>&1
if command -v dialog >/dev/null 2>&1; then
  dialog --backtitle "AIC8800 WiFi (TX1U Nano)" --msgbox "Driver removed.\nReboot the R36S." 10 50
else
  echo "Driver removed. Reboot."; sleep 5
fi
exit 0
