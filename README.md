# MushiPad Pro (RK3399) standalone Linux SDK

Standalone build tree for the MushiPad Pro tablet (`mushipad-pro`, RK3399,
serial `220101000289`). It keeps the board DTS/defconfig, the reusable
Rockchip Linux 6.1 kernel artifacts, the Debian 13 (trixie) arm64 rootfs and
the boot/initramfs packaging scripts together so the bring-up can be repeated
without depending on the RK3576 SDK workspace.

> Hardware flashing is **not** performed by these scripts. Read the
> U-Boot / rollback section before touching a real device.
>
> Repository hygiene: source/configs/scripts/docs and small required assets
> (firmware, logos, busybox, resource_tool, loader) are tracked; build outputs
> and intermediates (`build-mushipad/`, `out/`, rootfs staging, `*.ext4`,
> `*.img`, `*.dtb`, `*.ko`, `*.cpio.gz`, `.deb`, and the large upstream GNOME
> base tarball) are gitignored. The full Rockchip Linux 6.1 source tree
> (`kernel-6.1/`) and bundled cross toolchain (`prebuilts/`) are gitignored
> local dependencies populated by `scripts/setup-local-deps.sh` from an
> RK3576 SDK checkout. The mainline v6.19 kernel additions are snapshotted
> under `board/mushipad-pro/kernel-mainline/`.

## Directory layout

```
RK3399_MushiPad_Linux/
├── build.sh                         # build/reuse/pack/verify entry point
├── README.md
├── kernel/                          # mainline v6.19 git worktree (owned by kernel integration)
└── board/mushipad-pro/
    ├── artifacts/
    │   ├── Image-6.1-full           # reusable RK3399 6.1 Image (41140232 bytes)
    │   ├── config-6.1-full          # full 6.1 .config matching Image-6.1-full
    │   ├── rk3399-mushipad-pro.dtb  # snapshot DTB
    │   └── boot_full.img            # snapshot bring-up boot image
    ├── boot/
    │   ├── resource_root/           # logo.bmp, logo_kernel.bmp, rk-kernel.dtb
    │   ├── resource.img             # RSCE resource image (second stage)
    │   ├── initramfs_boot.cpio.gz   # bring-up diagnostic initramfs
    │   ├── initramfs_debian.cpio.gz # Debian squashfs+overlay initramfs
    │   ├── boot_debian.img          # Android bootimg for recovery p7 test
    │   └── boot_full.img            # bring-up bootimg
    ├── debian/
    │   ├── upstream/                # linaro-trixie-gnome-alip tarball (full GNOME base)
    │   ├── overlay/                 # MushiPad config/userspace/firmware/modules overlay
    │   ├── build-rootfs-gnome.sh    # full GNOME rootfs + ext4 builder
    │   ├── rootfs/                  # full Debian 13 GNOME arm64 rootfs (~2.1G)
    │   ├── rootfs.ext4              # 2560M ext4 for p11 (label mushipad-rootfs)
    │   └── rootfs-minimal-20261221/ # previous minimal bring-up rootfs (backup)
    ├── initramfs/                   # busybox static + diagnostic init (init.bringup backup)
    ├── initramfs-debian/            # busybox static + Debian switch_root/overlay init
    ├── kernel/                      # Rockchip Linux 6.1 source overlay + config snapshot
    │   ├── 6.1/                     # files installed into KERNEL_DIR (DTS, touch driver)
    │   ├── config-6.1-full          # full 6.1 .config snapshot
    ├── logs/                        # dmesg from 6.1 bring-up (console/full)
    ├── notes/bringup-notes.md       # U-Boot hash finding, partition notes, TODO
    └── tools/
        ├── mkbootimg_rk.py          # Android bootimg with Rockchip U-Boot SHA1 id
        ├── verify_bootimg.py        # verify id + 4-byte alignment
        ├── resource_tool            # Rockchip RSCE packer (host x86_64)
        └── rk3399_loader_v1.30.130.bin
```

The top-level `kernel/` is the mainline v6.19 worktree (optional, local);
the working 6.1 tree is `kernel-6.1/` (gitignored, populated by setup).
`board/mushipad-pro/kernel/6.1/` is the MushiPad overlay (DTS, touch driver,
defconfig) that `./build.sh install-dts` (and `kernel-build`) installs into
`KERNEL_DIR`.

## Quick start

Fresh clone -> local deps -> usable firmware images:

```bash
cd /home/igni/Downloads/RK3399_MushiPad_Linux

# 1. Populate gitignored deps from an RK3576 SDK checkout
#    (GCC 10.3 aarch64 toolchain, clean kernel-6.1/ source, GNOME base tarball)
./scripts/setup-local-deps.sh /path/to/RK3576_Linux6.1_BL01_v1.2.0

# 2. Build kernel Image + DTB + modules with the bundled toolchain (~2 min)
./build.sh kernel-build

# 3. Build full Debian GNOME rootfs ext4 (needs network + sudo for chroot apt)
FRESH=1 ./build.sh rootfs-gnome

# 4. Pack resource + Android bootimg for p7 and verify
./build.sh bootimg
./build.sh verify
```

Individual phases:

```bash
./build.sh kernel            # stage/reuse artifacts/Image-6.1-full + rk-kernel.dtb
./build.sh initramfs         # pack initramfs_boot.cpio.gz + initramfs_debian.cpio.gz
./build.sh resource          # pack boot/resource.img from boot/resource_root
./build.sh bootimg           # boot/boot_debian.img (p11 ext4 initramfs)
./build.sh bootimg-bringup   # boot/boot_full.img (diagnostic bring-up initramfs)
./build.sh rootfs-gnome      # full GNOME rootfs staging + debian/rootfs.ext4
./build.sh rootfs-ext4       # repack debian/rootfs.ext4 from existing rootfs/
./build.sh rootfs-tar        # debian/rootfs.tar + debian/rootfs.tar.gz (root:root)
./build.sh rootfs-squashfs   # legacy small-rootfs squashfs target
./build.sh verify            # bootimg SHA1 id + alignment + rootfs sanity
./build.sh help
```

### Kernel build / reuse

`kernel-build` compiles the external Rockchip Linux 6.1 source tree
(`KERNEL_DIR`, default `./kernel-6.1`), auto-installs the MushiPad overlay
(`board/mushipad-pro/kernel/6.1/`) if missing, writes an out-of-tree build to
`out/kernel-build/`, and refreshes `artifacts/` plus the required modules in
`out/kernel-build/modules-stage/` (`bcmdhd`, `panfrost`, `drm_shmem_helper`,
`gpu-sched`). The bundled GCC 10.3 toolchain in `prebuilts/` is auto-detected
and put first on `PATH`; set `CROSS_COMPILE` to override it.

```bash
# minimal cross-compile (uses kernel-6.1/ and prebuilts/)
./build.sh kernel-build

# or against an explicit external kernel tree
KERNEL_DIR=/path/to/rockchip-linux-6.1 ./build.sh kernel-build
```

Avoid relying on host `aarch64-linux-gnu-gcc` for this kernel: host GCC 11+
can trip `-Werror` in unrelated Rockchip drivers; the bundled 10.3 toolchain
is what produced the working image. The mainline v6.19 additions are kept in
`board/mushipad-pro/kernel-mainline/`.

Key environment overrides: `KERNEL_IMAGE`, `KERNEL_DTB`, `KERNEL_DIR`,
`REBUILD_KERNEL=1`, `CROSS_COMPILE`, `BOOT_CMDLINE`, `BOOT_CMDLINE_FULL`,
`ROOTFS_DIR`, `ROOTFS_EXT4_SIZE_MB` (default 2560), `BASE_TAR`,
`MODULES_TREE`, `ROOTFS_SQUASHFS_COMP` (default `gzip`), `JOBS`.

### Debian rootfs

The full Debian 13 (trixie) GNOME arm64 rootfs is materialised inside this SDK
at `board/mushipad-pro/debian/rootfs/`, ported from the RK3576 SDK Debian
chain (`debian/linaro-trixie-gnome-alip-20260722-1.tar.gz`) plus the MushiPad
overlay layer in `board/mushipad-pro/debian/overlay/`.

- Base: 987 MiB full GNOME tarball (`upstream/linaro-trixie-gnome-alip-20260722-1.tar.gz`),
  ~2.1G after trimming non-en/zh locales, docs/help/man and apt caches to fit
  the 2.5 GiB `system` partition `p11`.
- Overlay: hostname `mushipad`, user `mushi` (uid 1000, GDM Wayland autologin),
  root serial autologin on `ttyGS0`, `adbd.service` + `mushipad-adb-gadget`,
  Bluetooth `mushipad-bt.service`, Wi-Fi firmware for BCM43455C0 and
  `bcmdhd.ko`, Panfrost modules, `Himax_firmware.bin`, `iio-sensor-proxy`,
  `xinput`, NetworkManager/desktop tweaks, and session defaults that keep the
  screen unlocked/awake.
- Extra packages installed via chroot apt: `adbd`, `xinput`, `iio-sensor-proxy`,
  `gnome-shell-extension-desktop-icons-ng`, `wireless-regdb`,
  `network-manager-gnome`, `gnome-tweaks`, `fonts-noto-cjk`.
- `rootfs.ext4`: 2560 MiB ext4, label `mushipad-rootfs`, built with `mke2fs -d`;
  this is the p11 rootfs booted by `initramfs-debian/init`.
- `rootfs-minimal-20261221/` and `.minimal-20261221` images are the previous
  minimal bring-up rootfs kept as a rollback reference.

`initramfs-debian/init` keeps the Android BCB in `misc` intact (so U-Boot keeps
selecting recovery `p7` on every power-on), starts the USB ACM gadget
(`ttyGS0`), then mounts the ext4 rootfs from p11 (`mmcblk0` offset
`0x31800000`) and `switch_root`s. `initramfs/init` remains the diagnostic /
bring-up variant used by `boot_full.img`.

Rebuild the full rootfs and ext4 image (needs network + sudo for chroot apt;
compiled `.ko` modules come from `out/kernel-build/modules-stage/` via
`./build.sh rootfs-gnome` or `MODULES_TREE=...`):

```bash
FRESH=1 ./build.sh rootfs-gnome
# or reuse existing staging rootfs/ and only apply overlay + repack:
SKIP_APT=1 ./build.sh rootfs-gnome
# without build.sh helper:
BASE_TAR=/path/to/linaro-trixie-gnome-alip-20260722-1.tar.gz \
MODULES_TREE=$PWD/out/kernel-build/modules-stage \
FRESH=1 ./board/mushipad-pro/debian/build-rootfs-gnome.sh
```

## Device backup

Full backup captured 2026-12-21 via `adb root` (Android 8.1.0, kernel 4.4.167)
is stored **outside** the SDK at:

`/home/igni/backup/mushipad-pro-220101000289/`

Contents:

- `partitions/mmcblk0p1.img.gz` … `mmcblk0p16.img.gz`, `mmcblk0boot0/1.img.gz`,
  `mmcblk0rpmb.bin` — full raw partition backups (`p16` userdata ~26 GB)
- `boot.p6.img`, `kernel.p5.img` (RKNL header + Image), `resource.p4.img`
- `Image.from_p5`, `Image.from_boot.p6`, `fdt.runtime.dtb/.dts`,
  `dtb.from_resource.dtb/.dts`, `kernel.config`, `config.gz`
- `cmdline.txt`, `proc_version.txt`, `meta/device_info.txt`, `meta/tree.txt`
- `README.txt` (capture commands), `SHA256SUMS`, `verify.log` (all partition
  sizes verified after backup)

`board/mushipad-pro/boot/resource_root/logo*.bmp` were extracted from the stock
resource image. Do not write to `uboot (p1)` / `trust (p2)` during normal
bring-up.

## U-Boot limitations (RK3399, U-Boot 2014.10-RK3399-06)

These are hard constraints of the stock bootloader, all observed on device:

1. **Boot/recovery images must carry a valid Rockchip SHA1 `id`.**
   The old U-Boot verifies an SHA1 over the *loaded* kernel/ramdisk/second
   bytes plus selected header fields and compares it with the 20-byte `id`
   at header offset 576 (the rest of the 32-byte field is zero). A standard
   AOSP `mkbootimg` id, an all-zero id, or a random id makes U-Boot print
   `boot or recovery image sha mismatch!` and fall back to Rockchip
   rockusb/loader mode (`2207:330c`). `tools/mkbootimg_rk.py` implements the
   algorithm:

   ```
   SHA1(
     kernel || le32(kernel_size) ||
     ramdisk || le32(ramdisk_size) ||
     second || le32(second_size) ||
     header[32:36]   # tags_addr
     header[36:40]   # page_size
     header[40:48]   # header_version + os_version
     header[48:64]   # name (16 bytes)
     header[64:576]  # cmdline (512 bytes, zero padded)
   )
   ```

   The digest is stored at offset 576..596, followed by 12 zero bytes.
   `./build.sh verify` recomputes it with `tools/verify_bootimg.py`.

2. **Kernel / ramdisk / second-stage segment sizes must be 4-byte aligned.**
   U-Boot hashes segments through its hardware SHA path which works on
   4-byte words. If `kernel_size`, `ramdisk_size` or `second_size` is not a
   multiple of 4, the computed hash differs and U-Boot falls back to rockusb.
   `build.sh` pads temporary segment copies to 4 bytes (`truncate`) before
   calling `mkbootimg_rk.py`; `verify_bootimg.py` flags any unaligned image.
   (Existing Image/DTB/resource sizes are naturally aligned; gzip initramfs
   output may need 1–3 bytes of trailing padding.)

3. **Linux 6.1 needs `blkdevparts=`, not Rockchip `mtdparts=`.**
   Android 4.4 parsed `mtdparts=rk29xxnand:...`; mainline/Rockchip 6.1 does
   not create the eMMC partition nodes from it. The DTS `chosen.bootargs`
   therefore contains an explicit `blkdevparts=mmcblk0:...` byte-offset/byte-size
   table. It deliberately omits the 4 MiB `parameter` entry at offset 0, so
   Linux numbers `mmcblk0p1..p16` exactly like Android `by-name`:

   | Linux | Android name | Offset | Size | Notes |
   |---|---|---|---|---|
   | (none) | parameter | `0x0` | 4 MiB | U-Boot parameter, not exposed to Linux |
   | p1 | uboot | `0x400000` | 4 MiB | never overwrite |
   | p2 | trust | `0x800000` | 4 MiB | never overwrite |
   | p3 | misc | `0xc00000` | 4 MiB | Android BCB; keeps `boot-recovery` so p7 boots on power-on |
   | p4 | resource | `0x1000000` | 16 MiB | RSCE image (DTB + logos) |
   | p5 | kernel | `0x2000000` | 32 MiB | stock kernel blob |
   | p6 | boot | `0x4000000` | 32 MiB | stock Android boot; keep intact |
   | p7 | recovery | `0x6000000` | 64 MiB | MushiPad Debian test slot |
   | p8 | backup | `0xa000000` | 112 MiB | Debian squashfs + diagnostic markers |
   | p9 | security | `0x11000000` | 4 MiB | |
   | p10 | cache | `0x11400000` | 512 MiB | Android cache; ext4 rootfs alternative |
   | p11 | system | `0x31400000` | 2.5 GiB | stock Android system |
   | p12 | metadata | `0xd1400000` | 16 MiB | |
   | p13 | vendor | `0xd2400000` | 512 MiB | |
   | p14 | oem | `0xf2800000` | 512 MiB | |
   | p15 | frp | `0x112800000` | 512 KiB | |
   | p16 | userdata | `0x112880000` | rest | |

   If `parameter` is included as the first `blkdevparts` entry, every Linux
   partition number shifts by one and clearing `p3` wipes `trust` instead of
   `misc` — this happened during bring-up and was recovered from backup.

4. **`fastboot boot` is not usable on this U-Boot.**
   Tests with both our image and a trimmed stock boot image froze the device
   in an unresponsive `2207:330c` rockusb/MaskROM state; recovery required a
   ~10 s power-key hard reset. Do **not** use `fastboot boot`.
   `adb reboot bootloader` enters Rockchip rockusb/loader mode (also
   `2207:330c`), not Android fastboot; `adb shell reboot fastboot` enters
   Android Fastboot (`2207:0006`) but `fastboot boot` still fails/hangs.
   Flashing in rockusb via `rkdeveloptool` (`rl`/`wl`, LBA = 512-byte sectors)
   was verified byte-for-byte; prefer it and always read back/check md5. Use
   caution with `upgrade_tool WL` (offset surprises were seen during bring-up).

5. **Recovery `p7` is the safe test slot.**
   Keep `boot` `p6` stock Android untouched. Pack the test image into
   `recovery` `p7` (64 MiB; current `boot_debian.img` is ~43 MiB) and trigger
   with `adb shell reboot recovery` (BCB in `misc`). Debian lives on p7+p11,
   so the BCB `boot-recovery` flag is kept in place and U-Boot selects p7 on
   every power-on. (Stock Android p11 is overwritten by Debian, so clearing
   the BCB would make U-Boot try p6 Android and fail; restore stock partitions
   before clearing `misc` at LBA `0x6000`.) If the kernel fails before init,
   the device may land in rockusb (`2207:330c`); `upgrade_tool RD` /
   power-cycle recovers.

6. **Android `install-recovery.sh` restores `p7`.**
   Booting stock Android rewrites the recovery partition from its internal
   backup. A Debian test image written to `p7` is therefore transient: after
   any Android boot, re-flash `p7` immediately before `adb shell reboot recovery`.

### Android rollback checklist

- `p6` (boot) stays stock; `p1/p2` are never written by the build/test flow.
- Debian rootfs lives on `p11` (2560M ext4); stock Android still boots and
  exposes ADB if selected. `p8` squashfs is legacy minimal-rootfs only.
- `p8` on-device backup content is overwritten by the squashfs/markers; the
  full original backup remains at `/home/igni/backup/mushipad-pro-220101000289`.
- To restore stock partitions: from Android `adb root` + `dd`/`cat`, or in
  rockusb with `rkdeveloptool wl <LBA> <file>` using the backup `.img.gz`
  (decompress first; LBA = offset / 512; e.g. `p7` recovery LBA `0x30000`,
  `p6` boot LBA `0x20000`, `p4` resource LBA `0x8000`, `p3` misc LBA `0x6000`).
- If Android boot fails, clear `misc` (4 MiB zeros at LBA `0x6000`) and reset;
  keep stock `p6` untouched as the primary fallback.

## Current boot parameters

DTS `chosen.bootargs` (`board/mushipad-pro/kernel/6.1/arch/arm64/boot/dts/rockchip/rk3399-mushipad-pro.dts`):

```
earlycon=uart8250,mmio32,0xff1a0000 console=ttyS2,1500000 loglevel=7 panic=5 \
root=/dev/mmcblk0p10 rw rootwait \
blkdevparts=mmcblk0:0x400000@0x400000(uboot),0x400000@0x800000(trust),0x400000@0xc00000(misc),0x1000000@0x1000000(resource),0x2000000@0x2000000(kernel),0x2000000@0x4000000(boot),0x4000000@0x6000000(recovery),0x7000000@0xa000000(backup),0x400000@0x11000000(security),0x20000000@0x11400000(cache),0xa0000000@0x31400000(system),0x1000000@0xd1400000(metadata),0x20000000@0xd2400000(vendor),0x20000000@0xf2800000(oem),0x80000@0x112800000(frp),-@0x112880000(userdata)
```

Android bootimg command lines built by `build.sh`:

- `boot_debian.img`: `console=ttyS2,1500000 earlycon=uart8250,mmio32,0xff1a0000 loglevel=7 panic=5 cma=64M`
- `boot_full.img`: `console=ttyS2,1500000 earlycon=uart8250,mmio32,0xff1a0000 loglevel=7 panic=5 cma=64M`

Bootimg layout constants (`tools/mkbootimg_rk.py`): kernel addr `0x10008000`,
ramdisk addr `0x11000000`, second addr `0x10f00000`, tags addr `0x10000100`,
page size 2048, os_version `0x1004013a`, second stage = `resource.img`.

`dmesg` confirms the 6.1 kernel booted as
`Linux version 6.1.118-rt36 ... #183 SMP PREEMPT_RT` with
`Machine model: MushiPad Pro (RK3399)`; PMIC (rk808/syr827/syr828), eMMC,
USB DWC3 peripheral, FUSB302/Type-C and configfs gadget are up. Serial debug
is USB ACM gadget (`/dev/ttyGS0` on target, `/dev/ttyACM*` on host) with
systemd autologin root; the on-board `ttyS2` is at 1500000 baud.

## Verification commands (run and passing)

```bash
cd /home/igni/Downloads/RK3399_MushiPad_Linux
bash -n build.sh
python3 -m py_compile board/mushipad-pro/tools/*.py
./build.sh all
./build.sh verify
python3 board/mushipad-pro/tools/verify_bootimg.py \
  board/mushipad-pro/boot/boot_debian.img \
  board/mushipad-pro/boot/boot_full.img
dumpe2fs -h board/mushipad-pro/debian/rootfs.ext4 2>/dev/null | \
  grep 'Filesystem volume name'
debugfs -R 'stat /etc/passwd' board/mushipad-pro/debian/rootfs.ext4 2>/dev/null | \
  grep -E 'User:|Group:'
tar -tzvf board/mushipad-pro/debian/rootfs.tar.gz | head
unsquashfs -s board/mushipad-pro/debian/rootfs.squashfs | head -6
```

Expected highlights: boot images report `OK` with calculated id equal to the
stored id and `aligned=True`; ext4 label is `mushipad-rootfs` with files owned
by `0/0`; tar entries are `0/0`; squashfs is a valid gzip-compressed image
with `all-root` ownership. `logs/dmesg_6.1_full.txt` and
`logs/dmesg_61_console.txt` are the captured bring-up logs.

## Known follow-ups

- Mainline v6.19 kernel / Panfrost integration is handled separately in
  `kernel/`; keep this scaffold's `board/mushipad-pro/kernel/` snapshot in
  sync when the 6.1 DTS changes.
- DSI panel probe (`bpc`/panel init), Type-C role and audio still need
  validation on hardware; see `notes/bringup-notes.md`.
- The full GNOME rootfs exceeds `p8` (112 MiB); it boots from `p11` ext4.
  Keep `p8`/squashfs only for legacy minimal bring-up images.
