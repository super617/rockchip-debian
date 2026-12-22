# MushiPad Pro (RK3399) bring-up notes

Snapshot: 2026-12-21, based on live bring-up work in the RK3576 SDK workspace.

## Captured facts

- Device: MushiPad Pro, RK3399, serial `220101000289`; stock Android 8.1.0
  userdebug, kernel 4.4.167; U-Boot `2014.10-RK3399-06`.
- Full backup: `/home/igni/backup/mushipad-pro-220101000289/` (all partitions
  p1..p16 + boot0/boot1/rpmb, verified by `verify.log`; README and SHA256SUMS
  included).
- Working 6.1 kernel: `Linux 6.1.118-rt36 #183 SMP PREEMPT_RT aarch64`,
  model `MushiPad Pro (RK3399)`; config snapshot in
  `board/mushipad-pro/kernel/config-6.1-full`, defconfig
  `board/mushipad-pro/kernel/mushipad_pro_linux_defconfig`.
- Booted via stock Android `recovery` partition `p7` (64 MiB) using a custom
  Android bootimg; stock `boot` `p6` was left untouched.
- Serial/diagnostics: USB ACM gadget `/dev/ttyGS0` (host `/dev/ttyACM*`),
  initramfs clears misc BCB early; `p8` used for marker/dmesg in bring-up.

## U-Boot custom boot-image hash (from U-Boot disassembly @0x21154c)

The old Rockchip U-Boot hashes the *in-memory loaded* kernel, ramdisk and
second-stage data plus selected header fields, then compares 20 bytes with
the header `id` field at offset 0x240 (576):

```
sha1(
  kernel_data,  le32(kernel_size),
  ramdisk_data, le32(ramdisk_size),
  second_data,  le32(second_size),
  hdr[32:36],   // tags_addr
  hdr[36:40],   // page_size
  hdr[40:48],   // header_version + os_version
  hdr[48:64],   // name
  hdr[64:576],  // cmdline (512 bytes)
)
```

- Header segment sizes must be multiples of 4 because the hardware SHA path
  operates on 4-byte words; non-aligned sizes mismatch and U-Boot drops into
  rockusb (`2207:330c`). `build.sh` pads temp segment copies to 4 bytes.
- Zero/random/AOSP-style id => `boot or recovery image sha mismatch!` fallback.
- `tools/mkbootimg_rk.py` writes `digest + 12 zero bytes` at offset 576 and is
  verified in `boot_debian.img` / `boot_full.img`.
- `tools/resource_tool` packs `resource.img` (second stage): pass files
  `logo_kernel.bmp logo.bmp rk-kernel.dtb` with `--root=...` to get the same
  index order as stock (`logo.bmp` first, dtb last).

## Partition mapping trap

`blkdevparts` offsets/sizes are bytes. The stock Android layout has a 4 MiB
`parameter` region at offset 0 which U-Boot consumes; Android's `mtdparts`
does not list it as p1. Including `parameter` first in Linux `blkdevparts`
shifts all Linux partition numbers by one (`p3` becomes trust instead of misc)
and caused trust/recovery overwrites during bring-up (recovered from backup
via rockusb). The DTS in this SDK starts at `uboot @0x400000` so Linux p1..p16
matches Android `by-name`.

## `fastboot boot` hazard

Two attempts with `fastboot boot` (our image and a trimmed stock image)
resulted in an unresponsive `2207:330c` Rockchip mode; `upgrade_tool RD`
timed out and a ~10 s power-key hard reset was required. Do not use it.
Rockusb raw read/write via `rkdeveloptool` (`rl`/`wl`, 512-byte LBA) worked
and was verified by md5 (used to restore p1..p7). `adb reboot bootloader`
goes to rockusb/loader, not fastboot; `adb shell reboot fastboot` gets
`2207:0006`, but `fastboot boot` still fails/hangs.

## Rootfs storage observations

- `p10` (cache, 512 MiB): Android modifies/formats cache on boot; an ext4
  Debian rootfs written there was wiped after an Android boot. It can still
  host `rootfs.ext4` only if booting Android will not touch it or with a
  dedicated init script; the current working flow uses `p8`.
- `p8` (backup, 112 MiB): not touched by Android normal boot. Squashfs of the
  196 MiB Debian rootfs is ~61 MiB gzip; initramfs mounts it read-only as
  overlay lowerdir with a 256 MiB tmpfs upperdir. Fast, writable, rollback-safe
  (only the on-device `backup` content is overwritten; external full backup
  exists).
- Android `install-recovery.sh` restores `p7` after booting Android; re-flash
  `boot_debian.img` to `p7` before each recovery test.

## Open issues at snapshot time

- DSI panel probe needed `bpc` / panel init validation; display not yet fully
  verified visually.
- Type-C role and audio probes still need on-device validation.
- Mainline v6.19 kernel + Panfrost port is being handled in a separate work
  stream in `kernel/`.
- The rootfs is minimal Debian trixie (no desktop); apt sources and resolved
  config remain in `/etc` for later extension.
