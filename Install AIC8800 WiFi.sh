#!/bin/bash
# Tools-menu installer: TP-Link Archer TX1U Nano (AIC8800) for R36S dArkOSRE 4.4.189
DIR="$(cd "$(dirname "$0")" && pwd)"
LOG="/roms/aic8800-install.log"
msg() {
  if command -v dialog >/dev/null 2>&1; then
    dialog --backtitle "AIC8800 WiFi (TX1U Nano)" --msgbox "$1" 16 64
  else
    echo "$1"; sleep 5
  fi
}
{
  echo "=== $(date) ==="; uname -a; lsusb 2>/dev/null
  sudo bash "$DIR/install.sh"
  echo "--- loading modules ---"
  sudo modprobe aic_load_fw 2>&1
  sudo modprobe aic8800_fdrv 2>&1
  sleep 3
  lsusb 2>/dev/null; ip link 2>/dev/null; lsmod | grep -i aic
  dmesg 2>/dev/null | tail -50
} > "$LOG" 2>&1
if ip link 2>/dev/null | grep -q wlan; then
  msg "WiFi interface found!\n\nGo to Options > WIFI and connect to your 2.4 GHz network.\n\nLog saved: roms/aic8800-install.log"
else
  msg "Installed, but no wlan yet.\n\n1. Adapter must be in the OTG port (not DC).\n2. Reboot with the adapter plugged in, then Options > WIFI.\n3. If still nothing, send roms/aic8800-install.log to Chrome Bot."
fi
exit 0
