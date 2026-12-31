# R36S AIC8800 Wi-Fi Driver

Make a TP-Link Archer TX1U Nano (AX300 Nano) USB Wi-Fi adapter work on an
R36S handheld running dArkOSRE.

**Tested working on 2026-12-31:** on an R36S running dArkOSRE (03082026),
kernel 4.4.189, the fix tool reported "Wi-Fi adapter WORKING! Found: wlan0"
after installing the firmware and switching the adapter out of storage mode.
Joining a network was not yet confirmed at the time of writing.

## What this is

The Archer TX1U Nano uses an AIC8800 chip. dArkOSRE / ArkOS on the R36S does
not ship a driver for it, so plugging it in does nothing: the adapter first
appears as a tiny USB storage device (`a69c:5721`) and never becomes Wi-Fi.

This package contains:

- Prebuilt kernel modules (`aic_load_fw.ko`, `aic8800_fdrv.ko`) for kernel
  4.4.189 aarch64
- AIC8800DC firmware files
- Install / uninstall scripts for the R36S Tools menu
- **Fix AIC8800 WiFi** tool: installs any missing firmware first, switches
  the adapter out of storage mode (`a69c:5721` -> `3625:0110`) with
  `usb_modeswitch`, loads the driver, and checks that `wlan0` appears

Adapter USB IDs: `2357:0147` and `3625:0110`; storage mode `a69c:5721`.
This adapter is 2.4 GHz only.

## Install

1. Download `aic8800-r36s.zip` from Releases and unzip it.
2. Copy the whole `aic8800-r36s` folder into the `tools` folder on your
   games card (TF1, or TF2 if you switched roms to SD2). Also copy
   `Fix AIC8800 WiFi.sh` from inside that folder into `tools` itself, so it
   shows in the Tools menu.
3. On the R36S: **Options > Tools > aic8800-r36s > Install AIC8800 WiFi**.
4. Plug the adapter into the **OTG** USB-C port (not the DC/charging port),
   using a USB-C OTG adapter if needed.
5. Run **Options > Tools > Fix AIC8800 WiFi** and wait. It should say
   "Wi-Fi adapter WORKING! Found: wlan0".
6. Go to **Options > WIFI** and join your **2.4 GHz** network. 5 GHz
   networks will not show up with this adapter.

If Wi-Fi does not appear after a reboot, run Fix AIC8800 WiFi again with
the adapter in the OTG port.

## Troubleshooting

- **No wlan / no networks:** run Fix AIC8800 WiFi with the adapter in the
  OTG port. The adapter starts in storage mode and must be switched first;
  the fix tool does this with `usb_modeswitch -v a69c -p 5721 -KQ`.
- **"Adapter switched, but no wlan appeared":** this was a missing firmware
  file (`fmacfw_patch_8800dc_u02.bin` in `/lib/firmware/aic8800DC/`). The
  current Fix tool installs the bundled firmware before switching, so make
  sure the whole `aic8800-r36s` folder (including `firmware/`) is in
  `tools`, then run Fix again. Rebooting with the adapter in the OTG port
  and running Fix again also helped in testing.
- **Still failing:** check the log file `aic8800-fix.log` in the root of
  your games card (`roms/aic8800-fix.log`). It records lsusb, firmware
  state, mode-switch result, and dmesg output.
- **Modules refuse to load:** these modules are built for kernel 4.4.189.
  If `uname -r` on your device is not `4.4.189` (for example a 5.10 kernel
  build), they will not load and must be rebuilt for that kernel.
- **Device freezes:** power off, remove the adapter, and run
  **Uninstall AIC8800 WiFi** from the Tools menu.
- WPA3-only networks may not connect; WPA2-PSK is expected to work.

## Uninstall

Run **Options > Tools > aic8800-r36s > Uninstall AIC8800 WiFi**, or
`sudo ./uninstall.sh`. This removes the modules, firmware, udev rule, and
boot-time loading. Install backups remain in `/root/aic8800-backup-*`.

## Build details

- Target: R36S (RK3326, aarch64), dArkOSRE (03082026), kernel 4.4.189
- Kernel source: christianhaitian/linux, branch `odroidgoA-4.4.y`,
  config `odroidgoa_tweaked_defconfig`, `CONFIG_LOCALVERSION_AUTO` disabled
- Toolchain: Arm GNU Toolchain 8.3-2019.03, aarch64-linux-gnu
- Driver source: Kiborgik/aic8800dc-linux-patched @ adc20ed
- One backport for kernel 4.4: added `#define WLAN_EID_RSNX 244` guard in
  `aic8800_fdrv/rwnx_compat.h`
- Modules: `aic_load_fw.ko` (82 KB), `aic8800_fdrv.ko` (567 KB), vermagic
  `4.4.189 SMP mod_unload aarch64`

dArkOSRE does not publish its kernel config, so the defconfig above is the
presumed match. It worked on the tested device, but other firmware builds
or clone boards may differ.

## Licenses

The install/fix scripts in this repo are MIT licensed (see LICENSE).
The kernel modules and firmware are from the AIC8800 driver source above
and are covered by the license in `DRIVER-LICENSE` (GPL). Firmware files
remain the property of their respective owners.
