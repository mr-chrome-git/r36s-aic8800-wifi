#!/bin/bash
# AIC8800 (TP-Link Archer TX1U Nano) installer for R36S ArkOS-family, kernel 4.4.189 aarch64
# UNTESTED on real hardware. Run as root on the device. Backs up anything it replaces.
set -u
cd "$(dirname "$0")" || exit 1
KREL="$(uname -r)"
echo "Kernel: $KREL  Arch: $(uname -m)"
if [ "$KREL" != "4.4.189" ]; then
  echo "STOP: these modules target kernel 4.4.189, you have $KREL. They will not load."
  echo "Send your uname -a output to whoever built this so it can be rebuilt."
  exit 1
fi
for m in aic_load_fw.ko aic8800_fdrv.ko; do
  [ -f "modules/$m" ] || { echo "STOP: modules/$m missing (not built yet?)"; exit 1; }
done
if command -v modinfo >/dev/null 2>&1; then
  for m in aic_load_fw.ko aic8800_fdrv.ko; do
    V="$(modinfo -F vermagic "modules/$m" 2>/dev/null)"
    echo "$m vermagic: $V"
    case "$V" in 4.4.189*) ;; *) echo "STOP: vermagic mismatch for $m"; exit 1;; esac
  done
fi
STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP="/root/aic8800-backup-$STAMP"
mkdir -p "$BACKUP"
MODDIR="/lib/modules/$KREL/kernel/drivers/net/wireless/aic8800"
mkdir -p "$MODDIR"
[ -d /lib/firmware/aic8800DC ] && cp -a /lib/firmware/aic8800DC "$BACKUP/" 
[ -f /etc/udev/rules.d/99-aic8800.rules ] && cp -a /etc/udev/rules.d/99-aic8800.rules "$BACKUP/"
install -m 644 modules/aic_load_fw.ko modules/aic8800_fdrv.ko "$MODDIR/"
mkdir -p /lib/firmware
rm -rf /lib/firmware/aic8800DC
cp -a firmware/aic8800DC /lib/firmware/
mkdir -p /etc/udev/rules.d /etc/modules-load.d
install -m 644 99-aic8800.rules /etc/udev/rules.d/99-aic8800.rules
printf 'aic_load_fw\naic8800_fdrv\n' > /etc/modules-load.d/aic8800.conf
depmod -a "$KREL" 2>/dev/null || depmod -a
udevadm control --reload-rules 2>/dev/null
echo "Installed. Backup: $BACKUP"
echo "Now: plug adapter into OTG port. If lsusb shows a69c:5721 (storage mode),"
echo "eject it:  eject /dev/sdX   (or usb_modeswitch -v a69c -p 5721 -KQ)"
echo "Then load: modprobe aic_load_fw && modprobe aic8800_fdrv && ip link"
echo "Then Options > Wi-Fi in EmulationStation. Log: dmesg | tail -50"
