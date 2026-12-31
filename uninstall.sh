#!/bin/bash
# Remove AIC8800 modules/firmware/rules installed by install.sh. Run as root.
set -u
KREL="$(uname -r)"
rmmod aic8800_fdrv 2>/dev/null
rmmod aic_load_fw 2>/dev/null
rm -rf "/lib/modules/$KREL/kernel/drivers/net/wireless/aic8800"
rm -rf /lib/firmware/aic8800DC
rm -f /etc/udev/rules.d/99-aic8800.rules /etc/modules-load.d/aic8800.conf
depmod -a "$KREL" 2>/dev/null || depmod -a
udevadm control --reload-rules 2>/dev/null
echo "Removed. Any backup is in /root/aic8800-backup-* (restore manually if needed)."
