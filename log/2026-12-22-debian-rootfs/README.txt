MushiPad Pro Debian rootfs port from RK3576 SDK -> standalone MushiPad SDK
Date: 2026-12-22
Workspace: /home/igni/Downloads/RK3399_MushiPad_Linux

Summary
-------
Ported the RK3576 SDK Debian build method to the MushiPad SDK: uses the full
Linaro GNOME base (not the earlier minimal debootstrap rootfs), applies the
MushiPad overlay and extra trixie packages, trims docs/locales to fit p11,
and packs a 2560 MiB ext4 rootfs for `system` (p11).

Source base
-----------
- upstream/linaro-trixie-gnome-alip-20260722-1.tar.gz (hardlink to RK3576 SDK
  debian/linaro-trixie-gnome-alip-20260722-1.tar.gz), 92832 tar entries.
- Extracted to board/mushipad-pro/debian/rootfs excluding removed dev nodes
  (devtmpfs is mounted by initramfs at boot).

Overlay / customizations
------------------------
- overlay/etc/{hostname,hosts,fstab,resolv.conf}, gdm3 autologin (mushi) with
  WaylandEnable=true, serial-getty@ttyGS0 root autologin.
- user mushi uid/gid 1000, groups adm/tty/dialout/cdrom/audio/video/plugdev/
  input/render/netdev; /home/mushi/.config/gnome-initial-setup-done marker.
- adbd package + custom usr/lib/systemd/system/adbd.service and
  usr/local/sbin/mushipad-adb-gadget; enabled in multi-user.target.wants.
- BCM43455C0 Wi-Fi firmware at /usr/lib/firmware and /vendor/etc/firmware
  (fw_bcm43455c0_ag.bin, nvram_ap6255.txt, fw_bcmdhd.bin/nvram.txt symlinks),
  bcmdhd.ko + modules-load.d/bcmdhd.conf.
- BCM4345C0.hcd for Bluetooth, mushipad-bt-init + mushipad-bt.service,
  bluetooth.service enabled; NetworkManager 99-wlan.conf (no random MAC).
- Panfrost modules (panfrost/gpu-sched/drm_shmem_helper) + modules-load.d/
  panfrost.conf; Himax_firmware.bin; himax_mmi.ko present for completeness.
- iio-sensor-proxy, xinput, network-manager-gnome, gnome-tweaks,
  gnome-shell-extension-desktop-icons-ng, wireless-regdb, fonts-noto-cjk.
- Autostart script mushipad-session.sh sets idle-delay=0, lock-enabled=false,
  idle-dim=false for user mushi.

Trim (to fit 2.5 GiB p11)
-------------------------
Removed /usr/share/{doc,help,man}, non-en/zh locales, /var/lib/apt/lists,
/var/cache/apt archives; kept all package metadata and GNOME resources
(backgrounds, desktop-icons extension, fonts, etc.).

Artifacts
---------
- board/mushipad-pro/debian/rootfs.ext4
  size 2684354560 bytes (2560 MiB), label mushipad-rootfs,
  md5 8041c61c804d6d49b2d950e9d810f561
  e2fsck -fn: pass (files from rootfs, 42922 entries)
- board/mushipad-pro/boot/boot_debian.img
  size 41822208 bytes, cmdline includes cma=64M, panel rotation=90,
  md5 34e68a26f1f2d0a7044f9054c98baf5d
  verify_bootimg.py: OK (SHA1 stored == calc, aligned=True)
  portrait rollback: boot/boot_debian_portrait.img
- board/mushipad-pro/boot/resource.img md5 3ddb46caba4a16833e8cbd7b11ef23ef
- board/mushipad-pro/initramfs-debian/init: boots p11 ext4 at raw offset
  0x31800000; busybox gzip initramfs raw cpio 512-byte aligned, gzip size
  mod4=0 (build.sh pack_cpio updated).
- Rebuild: board/mushipad-pro/debian/build-rootfs-gnome.sh (FRESH=1 rebuilds
  from upstream tar; SKIP_APT=1 repacks existing staging rootfs).

Device test (flashed via existing MaskROM rkdt_test, readback verified)
-----------------------------------------------------------------------
Writes:
  wl 0x30000 boot_debian.img  (p7 recovery)
  wl 0x6000  /tmp/misc_bcb16.img (4 MiB, sets misc BCB boot-recovery so p7 boots)
  wl 0x18a000 rootfs.ext4     (p11 system, 2560 MiB)
Readback:
  p7 full md5 (portrait image) = c14b2dbe649f5b54c3c9c874acedcb7b (True)
  p7 full md5 (rotation=90 image) = 34e68a26f1f2d0a7044f9054c98baf5d (True)
  p11 2 MiB prefix md5 = 92dc2dd6c086d3dd9f8cf3ff66f895d5 (True)

Booting new rootfs (serial /dev/ttyACM0, adb MUSHI0001):
- Linux 6.1.118-rt36 #192 PREEMPT_RT; systemctl is-system-running = running
- gdm3/adbd/bluetooth/NetworkManager/mushipad-bt all active; 0 failed units
- loginctl: session Type=wayland, user mushi active; gnome-shell running
- DSI connected/enabled/dpms On, backlight 200; mode 1200x2000 (portrait normal)
- 1210 dpkg packages; gnome-backgrounds, gnome-menus,
  gnome-shell-extension-desktop-icons-ng, iio-sensor-proxy, xinput,
  network-manager-gnome, fonts-noto-cjk, wireless-regdb, adbd installed
- gsettings: idle-delay 0, lock-enabled false, idle-dim false
- touch: [HXTP] himax driver detected HX83102E, /dev/input/event2 present
- Wi-Fi: wlan0 UP, iw scan finds SSIDs; BT: hci0 UP RUNNING 90:E8:68:6B:6C:C4,
  bluetoothctl scan discovers devices
- adb devices: MUSHI0001 device; USB gadget 18d1:0100 (ACM + ffs.adb)

Notes / next
------------
- `p8` squashfs flow is legacy (full rootfs does not fit 112 MiB); current
  boot uses p11 ext4.
- DTB rotation: panel node now carries `rotation = <90>` in
  boot/resource_root/rk-kernel.dtb; boot_debian.img was rebuilt and verified,
  and the device is now landscape with matching touch orientation under the
  GNOME Wayland session. Pre-rotation rollback copies are kept at
  boot/boot_debian_portrait.img and boot/resource_root/rk-kernel-portrait.dtb.
- Rollback: old minimal rootfs kept at debian/rootfs-minimal-20261221 and
  *.minimal-20261221; stock backup at /home/igni/backup/mushipad-pro-220101000289.
