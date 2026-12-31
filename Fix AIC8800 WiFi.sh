#!/bin/bash
# =============================================================================
#  Fix AIC8800 WiFi - TP-Link Archer TX1U Nano on R36S / dArkOSRE
#
#  Problem this fixes: the adapter starts as a tiny USB storage disk
#  (USB ID a69c:5721, "Aic MSC"). The Wi-Fi driver modules load fine,
#  but until that disk is EJECTED the adapter never becomes a Wi-Fi
#  device (2357:0147 / 3625:0110), so no wlan appears. The old udev
#  rule called /usr/bin/eject, which may not exist on dArkOSRE.
#
#  Stage 2 problem this also fixes: adapter switched to 3625:0110
#  but probe failed with "fmacfw_patch_8800dc_u02.bin file size
#  invalid 0 / No such file or directory" - firmware missing/empty
#  in /lib/firmware/aic8800DC. So firmware is checked/installed
#  from the bundled aic8800-r36s folder FIRST, before mode switch,
#  so the first probe can succeed. If probe already failed, the
#  modules are removed and reloaded to re-probe.
#
#  What this does, in order:
#   1. Logs everything to /roms/aic8800-fix.log
#   2. Checks /lib/firmware/aic8800DC, installs bundled firmware
#      if missing/empty (old dir backed up).
#   3. If the adapter is in storage mode, ejects it (eject, then
#      usb_modeswitch, then a python3 SCSI eject fallback) and waits
#      for it to reappear as a Wi-Fi device.
#   4. Installs a permanent helper /usr/local/bin/aic8800-eject and
#      points the udev rule at it, so future plug-ins auto-switch.
#      The old rule is backed up first.
#   5. Loads aic_load_fw + aic8800_fdrv and waits for a wlan device.
#   6. Shows the result. Success is only claimed if wlan exists.
#
#  Run from Options > Tools with the adapter in the OTG port (not DC).
#  Safety: only a /dev/sd* device whose USB vendor is a69c is ever
#  ejected. SD cards (mmcblk) are never touched. No DTB changes.
# =============================================================================

cd /tmp || exit 1
CURR_TTY="/dev/tty1"
sudo chmod 666 "$CURR_TTY" 2>/dev/null
reset
printf "\e[?25l" > "$CURR_TTY"
export TERM=linux
export XDG_RUNTIME_DIR="/run/user/$UID/"

if [[ ! -e "/dev/input/by-path/platform-odroidgo2-joypad-event-joystick" ]]; then
  sudo setfont /usr/share/consolefonts/Lat7-TerminusBold22x11.psf.gz 2>/dev/null
else
  sudo setfont /usr/share/consolefonts/Lat7-Terminus16.psf.gz 2>/dev/null
fi

BACKTITLE="Fix AIC8800 WiFi - R36S"
width=46
LOG="/roms/aic8800-fix.log"
[ -d /roms ] || LOG="/tmp/aic8800-fix.log"
SCRIPT_DIR=$(cd "$(dirname "$0")" 2>/dev/null && pwd)
[ -n "$SCRIPT_DIR" ] || SCRIPT_DIR="/roms/tools"
FW_DIR="/lib/firmware/aic8800DC"
FW_KEY="fmacfw_patch_8800dc_u02.bin"
FW_OK=0
FW_FIXED=0

log() { echo "[$(date '+%Y-%m-%d %H:%M:%S')] $*" >> "$LOG"; }
runlog() { log "+ $*"; "$@" >> "$LOG" 2>&1; log "  exit=$?"; }

Busy() {
  dialog --backtitle "$BACKTITLE" --infobox "$1" 6 $width > "$CURR_TTY" 2>/dev/null
}

# Timeout on every dialog: a frozen button mapper can never trap you.
Msg() {
  dialog --backtitle "$BACKTITLE" --timeout 90 --msgbox "$1" "${2:-12}" $width > "$CURR_TTY" 2>/dev/null
}

ExitFix() {
  printf "\033c" > "$CURR_TTY"
  pgrep -f gptokeyb | sudo xargs kill -9 2>/dev/null
  if [[ ! -e "/dev/input/by-path/platform-odroidgo2-joypad-event-joystick" ]]; then
    sudo setfont /usr/share/consolefonts/Lat7-Terminus20x10.psf.gz 2>/dev/null
  fi
  exit 0
}

# --- USB state helpers -------------------------------------------------------
# Prints every USB id as vendor:product, from lsusb if present, else sysfs.
UsbIds() {
  if command -v lsusb >/dev/null 2>&1; then
    lsusb 2>/dev/null | grep -oE 'ID [0-9a-fA-F]{4}:[0-9a-fA-F]{4}' | awk '{print tolower($2)}'
  else
    local d v p
    for d in /sys/bus/usb/devices/*/; do
      [ -f "$d/idVendor" ] && [ -f "$d/idProduct" ] || continue
      v=$(cat "$d/idVendor" 2>/dev/null); p=$(cat "$d/idProduct" 2>/dev/null)
      echo "${v}:${p}" | tr '[:upper:]' '[:lower:]'
    done
  fi
}

HasWifiId() { UsbIds | grep -qE '^(2357:0147|3625:0110)$'; }
HasStorageId() { UsbIds | grep -qE '^a69c:572[0-9a-f]$'; }

LogUsb() {
  log "--- lsusb ($1) ---"
  if command -v lsusb >/dev/null 2>&1; then
    lsusb >> "$LOG" 2>&1
  else
    log "(no lsusb; sysfs ids: $(UsbIds | tr '\n' ' '))"
  fi
}

# Find the /dev/sdX belonging to the a69c storage device, via sysfs.
# Verifies the USB vendor of an ancestor is a69c. Never returns mmcblk.
FindAicSd() {
  local blk devpath p v
  for blk in /sys/block/sd*; do
    [ -e "$blk" ] || continue
    devpath=$(readlink -f "$blk/device" 2>/dev/null)
    [ -n "$devpath" ] || continue
    p="$devpath"
    while [ "$p" != "/" ] && [ -n "$p" ]; do
      if [ -f "$p/idVendor" ]; then
        v=$(cat "$p/idVendor" 2>/dev/null | tr '[:upper:]' '[:lower:]')
        if [ "$v" = "a69c" ]; then
          echo "/dev/$(basename "$blk")"
          return 0
        fi
        break
      fi
      p=$(dirname "$p")
    done
  done
  return 1
}

# Poll up to $1 seconds for the Wi-Fi USB id. Returns 0 when seen.
WaitWifiId() {
  local tries=$1 i
  for ((i=0; i<tries; i++)); do
    HasWifiId && return 0
    sleep 1
  done
  HasWifiId
}

WlanIface() {
  local i
  for i in /sys/class/net/wlan*; do
    [ -e "$i" ] && basename "$i" && return 0
  done
  ip -o link show 2>/dev/null | awk -F': ' '$2 ~ /^wlan/ {print $2; exit}'
}


# --- firmware check/install (stage 2) ----------------------------------------
# Probe fails if $FW_DIR/$FW_KEY is missing or empty (size invalid 0).
FirmwareOk() {
  [ -s "$FW_DIR/$FW_KEY" ] && [ -s "$FW_DIR/lmacfw_rf_8800dc.bin" ]
}

LogFirmware() {
  log "--- firmware dir $FW_DIR ($1) ---"
  if [ -d "$FW_DIR" ]; then
    ls -l "$FW_DIR" >> "$LOG" 2>&1
  else
    log "firmware dir MISSING: $FW_DIR"
  fi
  if [ -e "$FW_DIR/$FW_KEY" ]; then
    log "$FW_KEY size: $(stat -c %s "$FW_DIR/$FW_KEY" 2>/dev/null || echo unknown) bytes"
  else
    log "$FW_KEY MISSING"
  fi
}

FindBundledFirmware() {
  local c
  for c in \
    "$SCRIPT_DIR/aic8800-r36s/firmware/aic8800DC" \
    "$SCRIPT_DIR/firmware/aic8800DC" \
    "$SCRIPT_DIR/aic8800DC" \
    "/roms/tools/aic8800-r36s/firmware/aic8800DC" \
    "/roms/tools/firmware/aic8800DC" \
    "/roms2/tools/aic8800-r36s/firmware/aic8800DC" \
    "/roms2/tools/firmware/aic8800DC" \
    "/roms/aic8800-r36s/firmware/aic8800DC" \
    "/roms2/aic8800-r36s/firmware/aic8800DC"
  do
    if [ -s "$c/$FW_KEY" ]; then
      echo "$c"
      return 0
    fi
    log "bundled firmware not at: $c"
  done
  return 1
}

EnsureFirmware() {
  LogFirmware "before"
  if FirmwareOk; then
    log "firmware OK in $FW_DIR"
    FW_OK=1
    return 0
  fi
  log "firmware missing/empty in $FW_DIR; looking for bundled copy (SCRIPT_DIR=$SCRIPT_DIR)"
  local src
  src=$(FindBundledFirmware)
  if [ -z "$src" ]; then
    log "no bundled firmware found next to script or in tools folders"
    FW_OK=0
    return 1
  fi
  log "bundled firmware found: $src"
  ls -l "$src" >> "$LOG" 2>&1
  runlog sudo mkdir -p /lib/firmware "$FW_DIR"
  if [ -d "$FW_DIR" ] && [ -n "$(ls -A "$FW_DIR" 2>/dev/null)" ]; then
    local bak="/lib/firmware/aic8800DC.bak-$(date '+%Y%m%d-%H%M%S')"
    log "backing up existing $FW_DIR to $bak"
    runlog sudo cp -a "$FW_DIR" "$bak"
  fi
  log "installing firmware: cp -a $src/. $FW_DIR/"
  if sudo cp -a "$src/." "$FW_DIR/" >> "$LOG" 2>&1; then
    log "firmware copy ok"
  else
    log "firmware copy FAILED (is rootfs read-only?)"
  fi
  sudo chmod 0644 "$FW_DIR"/* 2>>"$LOG"
  sync
  LogFirmware "after install"
  if FirmwareOk; then
    log "firmware now OK"
    FW_OK=1
    FW_FIXED=1
    return 0
  fi
  log "firmware STILL missing/empty after install attempt"
  FW_OK=0
  return 1
}

# Load (or reload to re-probe after a failed probe) and poll for wlan.
LoadDriverAndWait() {
  local secs="${1:-20}" i
  if lsmod 2>/dev/null | grep -q '^aic8800_fdrv'; then
    if [ "$FW_FIXED" -eq 1 ] || [ -z "$(WlanIface)" ]; then
      log "modules already loaded but no wlan / firmware was fixed; rmmod to re-probe"
      runlog sudo rmmod aic8800_fdrv
      runlog sudo rmmod aic_load_fw
      sleep 2
    fi
  fi
  runlog sudo modprobe aic_load_fw
  runlog sudo modprobe aic8800_fdrv
  wlan=""
  for ((i=0; i<secs; i++)); do
    wlan=$(WlanIface)
    [ -n "$wlan" ] && break
    sleep 1
  done
  [ -n "$wlan" ]
}

# --- python3 eject fallback (also used by the installed helper) --------------
# Tries CDROMEJECT ioctl, then SCSI START STOP UNIT (LoEj) via SG_IO.
PyEject() {
  local dev="$1"
  command -v python3 >/dev/null 2>&1 || return 1
  sudo python3 - "$dev" >> "$LOG" 2>&1 <<'PYEOF'
import ctypes, fcntl, os, struct, sys
dev = sys.argv[1]
fd = os.open(dev, os.O_RDWR | os.O_NONBLOCK)
ok = False
# 1) CDROMEJECT
try:
    fcntl.ioctl(fd, 0x5309, 0)
    print("python: CDROMEJECT ioctl ok")
    ok = True
except OSError as e:
    print("python: CDROMEJECT failed:", e)
# 2) SCSI START STOP UNIT, LoEj=1, Start=0  (CDB 1B 00 00 00 02 00)
try:
    cdb = bytes([0x1B, 0x00, 0x00, 0x00, 0x02, 0x00])
    sb = ctypes.create_string_buffer(32)
    cdb_buf = ctypes.create_string_buffer(cdb, len(cdb))
    # struct sg_io_hdr (linux/scsi/sg.h), 64-bit layout
    class SgIoHdr(ctypes.Structure):
        _fields_ = [
            ("interface_id", ctypes.c_int),
            ("dxfer_direction", ctypes.c_int),
            ("cmd_len", ctypes.c_ubyte),
            ("mx_sb_len", ctypes.c_ubyte),
            ("iovec_count", ctypes.c_ushort),
            ("dxfer_len", ctypes.c_uint),
            ("dxferp", ctypes.c_void_p),
            ("cmdp", ctypes.c_void_p),
            ("sbp", ctypes.c_void_p),
            ("timeout", ctypes.c_uint),
            ("flags", ctypes.c_uint),
            ("pack_id", ctypes.c_int),
            ("usr_ptr", ctypes.c_void_p),
            ("status", ctypes.c_ubyte),
            ("masked_status", ctypes.c_ubyte),
            ("msg_status", ctypes.c_ubyte),
            ("sb_len_wr", ctypes.c_ubyte),
            ("host_status", ctypes.c_ushort),
            ("driver_status", ctypes.c_ushort),
            ("resid", ctypes.c_int),
            ("duration", ctypes.c_uint),
            ("info", ctypes.c_uint),
        ]
    hdr = SgIoHdr()
    hdr.interface_id = ord('S')
    hdr.dxfer_direction = -1  # SG_DXFER_NONE
    hdr.cmd_len = len(cdb)
    hdr.mx_sb_len = 32
    hdr.cmdp = ctypes.cast(cdb_buf, ctypes.c_void_p).value
    hdr.sbp = ctypes.cast(sb, ctypes.c_void_p).value
    hdr.timeout = 5000
    fcntl.ioctl(fd, 0x2285, hdr)  # SG_IO
    print("python: SG_IO START STOP UNIT ok, status=%d host=%d driver=%d"
          % (hdr.status, hdr.host_status, hdr.driver_status))
    if hdr.status == 0:
        ok = True
except OSError as e:
    print("python: SG_IO failed:", e)
os.close(fd)
sys.exit(0 if ok else 1)
PYEOF
}

# --- permanent udev helper ---------------------------------------------------
InstallHelper() {
  local helper="/usr/local/bin/aic8800-eject"
  local rule="/etc/udev/rules.d/99-aic8800.rules"
  local tmp="/tmp/aic8800-eject.$$" ruletmp="/tmp/99-aic8800.rules.$$"
  local p

  cat > "$tmp" <<'HELPEOF'
#!/bin/sh
# aic8800-eject: switch AIC8800 adapter from storage mode to Wi-Fi mode.
# Called by udev with the sd device name (e.g. sda) or a full path.
# Only ever acts on a device whose USB vendor is a69c.
dev="$1"
case "$dev" in
  /dev/sd*) ;;
  sd*) dev="/dev/$dev" ;;
  *) exit 0 ;;
esac
name=$(basename "$dev")
# Verify vendor a69c via sysfs ancestors; refuse anything else.
p=$(readlink -f "/sys/block/$name/device" 2>/dev/null)
found=""
while [ -n "$p" ] && [ "$p" != "/" ]; do
  if [ -f "$p/idVendor" ]; then
    v=$(cat "$p/idVendor" 2>/dev/null | tr '[:upper:]' '[:lower:]')
    [ "$v" = "a69c" ] && found=1
    break
  fi
  p=$(dirname "$p")
done
[ -n "$found" ] || exit 0
# Give the block device a moment to settle.
sleep 1
if command -v eject >/dev/null 2>&1; then
  eject "$dev" 2>/dev/null && exit 0
fi
if command -v usb_modeswitch >/dev/null 2>&1; then
  usb_modeswitch -v a69c -p 5721 -KQ >/dev/null 2>&1 && exit 0
fi
if command -v python3 >/dev/null 2>&1; then
  python3 - "$dev" <<'PYEOF'
import fcntl, os, sys
try:
    fd = os.open(sys.argv[1], os.O_RDWR | os.O_NONBLOCK)
    try:
        fcntl.ioctl(fd, 0x5309, 0)  # CDROMEJECT
    finally:
        os.close(fd)
except OSError:
    pass
PYEOF
fi
exit 0
HELPEOF

  if sudo install -m 0755 "$tmp" "$helper" 2>>"$LOG"; then
    log "installed helper $helper"
  else
    log "FAILED to install helper $helper"
    rm -f "$tmp"
    return 1
  fi
  rm -f "$tmp"

  # Point every a69c storage rule at the helper instead of /usr/bin/eject.
  : > "$ruletmp"
  for p in 5721 5722 572a 5723 5724 5725 5726 5727 572c 572f; do
    echo "KERNEL==\"sd*\", ATTRS{idVendor}==\"a69c\", ATTRS{idProduct}==\"$p\", RUN+=\"$helper /dev/%k\"" >> "$ruletmp"
  done

  sudo mkdir -p /etc/udev/rules.d 2>/dev/null
  if [ -f "$rule" ]; then
    local bak="${rule}.bak-$(date '+%Y%m%d-%H%M%S')"
    if sudo cp -a "$rule" "$bak" 2>>"$LOG"; then
      log "backed up old rule to $bak"
    else
      log "WARNING: could not back up old rule $rule"
    fi
  fi
  if sudo install -m 0644 "$ruletmp" "$rule" 2>>"$LOG"; then
    log "installed udev rule $rule -> $helper"
  else
    log "FAILED to install udev rule $rule"
    rm -f "$ruletmp"
    return 1
  fi
  rm -f "$ruletmp"

  if command -v udevadm >/dev/null 2>&1; then
    runlog sudo udevadm control --reload-rules
  else
    log "udevadm not found; rule applies after reboot"
  fi
  return 0
}

# =============================================================================
#  Main
# =============================================================================
pgrep -f gptokeyb | sudo xargs kill -9 2>/dev/null
if [ -x /opt/inttools/gptokeyb ]; then
  /opt/inttools/gptokeyb -1 "Fix AIC8800 WiFi.sh" -c "/opt/inttools/keys.gptk" > /dev/null 2>&1 &
fi
trap 'pgrep -f gptokeyb | sudo xargs kill -9 2>/dev/null' EXIT

: > "$LOG" 2>/dev/null || LOG="/tmp/aic8800-fix.log"
log "=== Fix AIC8800 WiFi ==="
log "kernel: $(uname -a)"
for t in eject usb_modeswitch python3 lsusb udevadm modprobe ip; do
  if command -v "$t" >/dev/null 2>&1; then
    log "tool $t: $(command -v "$t")"
  else
    log "tool $t: MISSING"
  fi
done
LogUsb "start"
log "lsmod aic: $(lsmod 2>/dev/null | grep -i aic | tr '\n' ';')"
log "net ifaces: $(ls /sys/class/net 2>/dev/null | tr '\n' ' ')"

Busy "Checking Wi-Fi firmware\nfirst...\nAdapter must be in the\nOTG port (not DC).\n\nPlease wait, do not unplug."

# --- 1. Firmware FIRST (before switch/probe) ---------------------------------
if ! EnsureFirmware; then
  sync
  Msg "Wi-Fi firmware missing.\n\n$FW_KEY is not in\n/lib/firmware/aic8800DC\nand no bundled copy was\nfound next to this tool.\n\nCopy the WHOLE\naic8800-r36s folder into\ntools (not just this file),\nor run Install AIC8800\nWiFi from that folder,\nthen run this again.\n\nLog: roms/aic8800-fix.log\n\nA = OK" 18
  ExitFix
fi

Busy "Fixing Wi-Fi adapter...\nAdapter must be in the\nOTG port (not DC).\n\nPlease wait, do not unplug."

# --- 2. Mode switch ----------------------------------------------------------
switched=0
if HasWifiId; then
  log "adapter already in Wi-Fi mode (2357:0147/3625:0110); skipping switch"
  switched=1
elif HasStorageId; then
  sd=$(FindAicSd)
  if [ -z "$sd" ]; then
    log "storage id a69c:572x present but no matching /dev/sd* found via sysfs"
  else
    log "storage device: $sd (vendor verified a69c)"
    # Never eject a mounted filesystem blindly: the aic disk should not
    # be mounted, but check and log; unmount only that exact device.
    if grep -q "^$sd " /proc/mounts; then
      log "$sd is mounted; unmounting it first"
      runlog sudo umount "$sd"
    fi

    if command -v eject >/dev/null 2>&1; then
      log "trying: eject $sd"
      runlog sudo eject "$sd"
      if WaitWifiId 8; then switched=1; log "eject worked"; fi
    else
      log "eject tool missing, skipping"
    fi

    if [ "$switched" -eq 0 ] && command -v usb_modeswitch >/dev/null 2>&1; then
      log "trying: usb_modeswitch -v a69c -p 5721 -KQ"
      runlog sudo usb_modeswitch -v a69c -p 5721 -KQ
      if WaitWifiId 8; then switched=1; log "usb_modeswitch worked"; fi
    fi

    if [ "$switched" -eq 0 ]; then
      # Device name may have changed after a partial switch; re-find.
      sd2=$(FindAicSd); [ -n "$sd2" ] && sd="$sd2"
      log "trying: python3 eject fallback on $sd"
      if PyEject "$sd"; then log "python eject sent"; else log "python eject failed"; fi
      if WaitWifiId 10; then switched=1; log "python eject worked"; fi
    fi
  fi
  LogUsb "after switch attempts"
else
  log "adapter not seen at all (no a69c:572x, no 2357:0147/3625:0110)"
  LogUsb "adapter missing"
fi

# --- 3. Permanent auto-switch for future plug-ins ----------------------------
Busy "Installing auto-switch\nfor next time...\n\nPlease wait."
if InstallHelper; then
  log "udev helper installed ok"
else
  log "udev helper install had problems (see above)"
fi

# If still in storage mode, one more eject via the new helper.
if [ "$switched" -eq 0 ] && HasStorageId; then
  sd=$(FindAicSd)
  if [ -n "$sd" ]; then
    log "retrying via installed helper on $sd"
    runlog sudo /usr/local/bin/aic8800-eject "$sd"
    if WaitWifiId 10; then switched=1; log "helper eject worked"; fi
    LogUsb "after helper retry"
  fi
fi

# --- 4. Load driver, wait for wlan -------------------------------------------
Busy "Loading Wi-Fi driver...\n\nPlease wait."
wlan=""
if ! LoadDriverAndWait 20; then
  # One re-probe attempt: probe may have failed before firmware existed.
  log "no wlan after first load; one rmmod/modprobe re-probe attempt"
  FW_FIXED=1
  LoadDriverAndWait 20
fi
log "wlan interface: ${wlan:-none}"
log "--- ip link ---"
ip link >> "$LOG" 2>&1
log "--- dmesg tail (aic/wlan/firmware) ---"
sudo dmesg 2>/dev/null | grep -iE 'aic|wlan|firmware' | tail -40 >> "$LOG" 2>&1
LogUsb "end"
sync

# --- 5. Result ---------------------------------------------------------------
if [ -n "$wlan" ]; then
  Msg "Wi-Fi adapter WORKING!\n\nFound: $wlan\n\nNow go to:\nOptions > WIFI\nand join your 2.4GHz\nnetwork.\n\nNext time it should\nswitch by itself.\n\nA = OK" 16
else
  if ! HasWifiId && ! HasStorageId; then
    why="Adapter not seen at all.\nIs it in the OTG port\n(not DC)? Try unplug,\nplug back into OTG,\nrun this again."
  elif HasStorageId; then
    why="Adapter is still in\nstorage mode - the\neject did not switch it."
  else
    why="Adapter switched, but\nno wlan appeared.\nDriver/firmware problem."
  fi
  Msg "Not fixed yet.\n\n$why\n\nSend roms/aic8800-fix.log\nto Chrome Bot (photo of\nthis screen is not enough).\n\nA = OK" 16
fi

ExitFix
