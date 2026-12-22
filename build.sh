#!/bin/bash
# Standalone RK3399 MushiPad Pro build helper.
# See README.md for the full flashing/rollback contract.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BOARD="${BOARD:-$ROOT/board/mushipad-pro}"
BOOT="$BOARD/boot"
DEBIAN="$BOARD/debian"
ARTIFACTS="$BOARD/artifacts"
TOOLS="$BOARD/tools"
KERNEL_SRC_DIR="$BOARD/kernel"
OUT="$ROOT/out"

# Rockchip Linux 6.1 kernel tree used for the image build (external checkout).
DEFAULT_KERNEL_DIR="$ROOT/kernel-6.1"
KERNEL_DIR="${KERNEL_DIR:-$DEFAULT_KERNEL_DIR}"

ROOTFS_DIR="${ROOTFS_DIR:-$DEBIAN/rootfs}"
INITRAMFS_DIR="${INITRAMFS_DIR:-$BOARD/initramfs}"
INITRAMFS_DEBIAN_DIR="${INITRAMFS_DEBIAN_DIR:-$BOARD/initramfs-debian}"
ROOTFS_EXT4_SIZE_MB="${ROOTFS_EXT4_SIZE_MB:-2560}"
ROOTFS_SQUASHFS_COMP="${ROOTFS_SQUASHFS_COMP:-gzip}"
JOBS="${JOBS:-$(nproc 2>/dev/null || echo 4)}"
MKE2FS="${MKE2FS:-$(command -v mke2fs || echo /usr/sbin/mke2fs)}"

BOOT_CMDLINE="${BOOT_CMDLINE:-console=ttyS2,1500000 earlycon=uart8250,mmio32,0xff1a0000 loglevel=7 panic=5 cma=64M}"
BOOT_CMDLINE_FULL="${BOOT_CMDLINE_FULL:-console=ttyS2,1500000 earlycon=uart8250,mmio32,0xff1a0000 loglevel=7 panic=5 cma=64M}"

if [ -z "${KERNEL_IMAGE:-}" ]; then
	KERNEL_IMAGE="$ARTIFACTS/Image-6.1-full"
fi
if [ -z "${KERNEL_DTB:-}" ]; then
	if [ -f "$BOOT/resource_root/rk-kernel.dtb" ]; then
		KERNEL_DTB="$BOOT/resource_root/rk-kernel.dtb"
	else
		KERNEL_DTB="$ARTIFACTS/rk3399-mushipad-pro.dtb"
	fi
fi

TOOLCHAIN_DIR="$ROOT/prebuilts/gcc/linux-x86/aarch64/gcc-arm-10.3-2021.07-x86_64-aarch64-none-linux-gnu"
if [ -z "${CROSS_COMPILE:-}" ]; then
	if [ -x "$TOOLCHAIN_DIR/bin/aarch64-none-linux-gnu-gcc" ]; then
		export PATH="$TOOLCHAIN_DIR/bin:$PATH"
		CROSS_COMPILE="aarch64-none-linux-gnu-"
	elif command -v aarch64-linux-gnu-gcc >/dev/null 2>&1; then
		CROSS_COMPILE="aarch64-linux-gnu-"
	elif command -v aarch64-none-linux-gnu-gcc >/dev/null 2>&1; then
		CROSS_COMPILE="aarch64-none-linux-gnu-"
	else
		CROSS_COMPILE="aarch64-linux-gnu-"
	fi
fi

log()  { printf '[mushi] %s\n' "$*"; }
warn() { printf '[mushi] WARN: %s\n' "$*" >&2; }
die()  { printf '[mushi] ERROR: %s\n' "$*" >&2; exit 1; }

mkdir -p "$OUT"

usage() {
	cat <<'EOF'
Usage: ./build.sh [target ...]

Targets:
  kernel              Stage/reuse kernel Image and DTB (default: reuse
                      artifacts/Image-6.1-full + boot/resource_root/rk-kernel.dtb).
                      Set REBUILD_KERNEL=1 to cross-compile from KERNEL_DIR.
  kernel-build        Force cross-compile Image + rk3399-mushipad-pro.dtb + needed modules.
  install-dts         Copy board/mushipad-pro/kernel/6.1 overlay (DTS, touch
                      driver, defconfig) into KERNEL_DIR.
  initramfs           Pack busybox initramfs cpio.gz for bringup + Debian.
  resource            Pack boot/resource.img via board/mushipad-pro/tools/resource_tool.
  bootimg             Build boot/boot_debian.img (p11 ext4 rootfs initramfs).
  bootimg-bringup     Build boot/boot_full.img (diagnostic initramfs).
  rootfs-gnome        Rebuild full Debian GNOME rootfs + rootfs.ext4 via debian/build-rootfs-gnome.sh.
  rootfs-ext4         Build debian/rootfs.ext4 via mke2fs -d (default 2560M, fits p11).
  rootfs-tar          Build debian/rootfs.tar and debian/rootfs.tar.gz (root-owned).
  rootfs-squashfs     Build debian/rootfs.squashfs for p8 squashfs+overlay boot.
  rootfs              Shorthand: rootfs-ext4 rootfs-tar rootfs-squashfs.
  all                 kernel + initramfs + resource + both bootimgs + rootfs.
  verify              Validate boot image custom SHA1 id, alignment, rootfs images.
  clean               Remove ./out (generated intermediates only).
  help                Show this message.

Environment overrides:
  KERNEL_DIR=/path/to/kernel-tree   Rockchip Linux 6.1 tree for kernel-build/install-dts
  KERNEL_IMAGE=... KERNEL_DTB=...   Reuse arbitrary Image/DTB
  REBUILD_KERNEL=1                  Make 'kernel' compile instead of reuse
  CROSS_COMPILE=...                 Toolchain prefix (default auto-detected)
  BOOT_CMDLINE=...                  boot_debian.img cmdline
  BOOT_CMDLINE_FULL=...             boot_full.img cmdline
  ROOTFS_DIR=...                    Debian rootfs staging directory
  ROOTFS_EXT4_SIZE_MB=2560          rootfs.ext4 size (matches p11 system partition)
  ROOTFS_SQUASHFS_COMP=gzip         mksquashfs compressor
EOF
}

do_install_dts() {
	[ -d "$KERNEL_DIR" ] || die "KERNEL_DIR not found: $KERNEL_DIR"
	local dtsdir="$KERNEL_DIR/arch/arm64/boot/dts/rockchip"
	[ -d "$KERNEL_SRC_DIR/6.1" ] || die "6.1 overlay missing: $KERNEL_SRC_DIR/6.1"
	cp -a "$KERNEL_SRC_DIR/6.1/." "$KERNEL_DIR/"
	if ! grep -q 'rk3399-mushipad-pro.dtb' "$dtsdir/Makefile"; then
		printf 'dtb-$(CONFIG_ARCH_ROCKCHIP) += rk3399-mushipad-pro.dtb\n' >> "$dtsdir/Makefile"
		log "appended dtb entry to $dtsdir/Makefile"
	fi
	log "installed MushiPad 6.1 DTS/touch-driver overlay into $KERNEL_DIR"
}

do_kernel_build() {
	[ -d "$KERNEL_DIR" ] || die "KERNEL_DIR not found: $KERNEL_DIR"
	local out_k="$OUT/kernel-build"
	mkdir -p "$out_k" "$ARTIFACTS" "$BOOT/resource_root"
	if [ ! -f "$KERNEL_DIR/drivers/input/touchscreen/hxchipset/himax_ic_HX83102.c" ] || \
	   [ ! -f "$KERNEL_DIR/arch/arm64/boot/dts/rockchip/rk3399-mushipad-pro.dts" ]; then
		log "MushiPad kernel overlay missing in $KERNEL_DIR; installing from board snapshot"
		do_install_dts
	fi
	log "kernel build: KERNEL_DIR=$KERNEL_DIR CROSS_COMPILE=$CROSS_COMPILE"
	if [ -f "$KERNEL_SRC_DIR/config-6.1-full" ]; then
		cp -f "$KERNEL_SRC_DIR/config-6.1-full" "$out_k/.config"
	else
		cp -f "$KERNEL_SRC_DIR/6.1/arch/arm64/configs/mushipad_pro_linux_defconfig" "$out_k/.config"
	fi
	make -C "$KERNEL_DIR" O="$out_k" ARCH=arm64 CROSS_COMPILE="$CROSS_COMPILE" olddefconfig
	make -C "$KERNEL_DIR" O="$out_k" ARCH=arm64 CROSS_COMPILE="$CROSS_COMPILE" \
		-j"$JOBS" Image rockchip/rk3399-mushipad-pro.dtb
	make -C "$KERNEL_DIR" O="$out_k" ARCH=arm64 CROSS_COMPILE="$CROSS_COMPILE" modules_prepare
	make -C "$KERNEL_DIR" O="$out_k" ARCH=arm64 CROSS_COMPILE="$CROSS_COMPILE" \
		-j"$JOBS" M=drivers/net/wireless/rockchip_wlan/rkwifi/bcmdhd modules
	make -C "$KERNEL_DIR" O="$out_k" ARCH=arm64 CROSS_COMPILE="$CROSS_COMPILE" \
		-j"$JOBS" M=drivers/gpu/drm modules
	local mods="$out_k/modules-stage"
	mkdir -p "$mods/drivers/net/wireless/rockchip_wlan/rkwifi/bcmdhd" \
		"$mods/drivers/input/touchscreen/hxchipset" \
		"$mods/drivers/gpu/drm/panfrost" \
		"$mods/drivers/gpu/drm/scheduler"
	cp -f "$out_k/drivers/net/wireless/rockchip_wlan/rkwifi/bcmdhd/bcmdhd.ko" \
		"$mods/drivers/net/wireless/rockchip_wlan/rkwifi/bcmdhd/"
	if [ -f "$out_k/drivers/input/touchscreen/hxchipset/himax_mmi.ko" ]; then
		cp -f "$out_k/drivers/input/touchscreen/hxchipset/himax_mmi.ko" \
			"$mods/drivers/input/touchscreen/hxchipset/"
	fi
	cp -f "$out_k/drivers/gpu/drm/panfrost/panfrost.ko" \
		"$mods/drivers/gpu/drm/panfrost/"
	cp -f "$out_k/drivers/gpu/drm/scheduler/gpu-sched.ko" \
		"$mods/drivers/gpu/drm/scheduler/"
	cp -f "$out_k/drivers/gpu/drm/drm_shmem_helper.ko" \
		"$mods/drivers/gpu/drm/"
	cp -f "$out_k/arch/arm64/boot/Image" "$ARTIFACTS/Image-6.1-full"
	cp -f "$out_k/arch/arm64/boot/dts/rockchip/rk3399-mushipad-pro.dtb" "$ARTIFACTS/rk3399-mushipad-pro.dtb"
	cp -f "$out_k/.config" "$ARTIFACTS/config-6.1-full"
	cp -f "$ARTIFACTS/rk3399-mushipad-pro.dtb" "$BOOT/resource_root/rk-kernel.dtb"
	KERNEL_IMAGE="$ARTIFACTS/Image-6.1-full"
	KERNEL_DTB="$ARTIFACTS/rk3399-mushipad-pro.dtb"
	log "kernel artifacts updated in $ARTIFACTS; module stage in $mods"
}

do_kernel() {
	if [ "${REBUILD_KERNEL:-0}" = "1" ]; then
		do_kernel_build
	fi
	[ -f "$KERNEL_IMAGE" ] || die "kernel Image not found: $KERNEL_IMAGE (set KERNEL_IMAGE or REBUILD_KERNEL=1)"
	[ -f "$KERNEL_DTB" ] || die "DTB not found: $KERNEL_DTB (set KERNEL_DTB or REBUILD_KERNEL=1)"
	cp -f "$KERNEL_IMAGE" "$OUT/Image"
	cp -f "$KERNEL_DTB" "$OUT/rk3399-mushipad-pro.dtb"
	log "kernel staged: $(stat -c '%s' "$OUT/Image") bytes Image, $(stat -c '%s' "$OUT/rk3399-mushipad-pro.dtb") bytes DTB"
}

pack_cpio() {
	local dir="$1" out="$2" tmp_raw tmp_gz sz rem lvl
	[ -d "$dir" ] || die "initramfs dir not found: $dir"
	[ -f "$dir/init" ] || die "init missing in $dir"
	[ -f "$dir/bin/busybox" ] || die "busybox missing in $dir/bin"
	mkdir -p "$dir/dev" "$dir/etc" "$dir/proc" "$dir/sys" "$dir/tmp"
	chmod 0755 "$dir/init" "$dir/bin/busybox" 2>/dev/null || true
	tmp_raw="$out.cpio.tmp"
	tmp_gz="$out.gz.tmp"
	rm -f "$tmp_raw" "$tmp_gz"
	(
		cd "$dir"
		LC_ALL=C find . -print | LC_ALL=C sort | cpio -o -H newc -R 0:0 --reproducible --quiet
	) > "$tmp_raw"
	sz=$(stat -c '%s' "$tmp_raw")
	rem=$(( sz % 512 ))
	if [ "$rem" -ne 0 ]; then
		truncate -s $(( sz + 512 - rem )) "$tmp_raw"
	fi
	for lvl in 5 4 6 8 7 9; do
		gzip -"$lvl" -n -c "$tmp_raw" > "$tmp_gz"
		sz=$(stat -c '%s' "$tmp_gz")
		[ $(( sz % 4 )) -eq 0 ] && break
	done
	mv -f "$tmp_gz" "$out"
	rm -f "$tmp_raw"
	log "packed $out ($(stat -c '%s' "$out") bytes, mod4=$(( $(stat -c '%s' "$out") % 4 )))"
}

do_initramfs() {
	pack_cpio "$INITRAMFS_DIR" "$BOOT/initramfs_boot.cpio.gz"
	pack_cpio "$INITRAMFS_DEBIAN_DIR" "$BOOT/initramfs_debian.cpio.gz"
}

do_resource() {
	local root="$BOOT/resource_root"
	local out="$BOOT/resource.img"
	local rt="$TOOLS/resource_tool"
	[ -x "$rt" ] || die "resource_tool missing: $rt"
	if [ -f "$OUT/rk3399-mushipad-pro.dtb" ]; then
		cp -f "$OUT/rk3399-mushipad-pro.dtb" "$root/rk-kernel.dtb"
	fi
	for f in logo.bmp logo_kernel.bmp rk-kernel.dtb; do
		[ -f "$root/$f" ] || die "resource file missing: $root/$f"
	done
	rm -f "$out"
	"$rt" --pack --root="$root" --image="$out" \
		"$root/logo_kernel.bmp" "$root/logo.bmp" "$root/rk-kernel.dtb"
	[ -f "$out" ] || die "resource_tool did not create $out"
	log "packed $out ($(stat -c '%s' "$out") bytes)"
}

pad4_copy() {
	local src="$1" dst="$2"
	cp -f "$src" "$dst"
	local sz aligned
	sz=$(stat -c '%s' "$dst")
	aligned=$(( (sz + 3) / 4 * 4 ))
	if [ "$aligned" -ne "$sz" ]; then
		truncate -s "$aligned" "$dst"
		warn "padded $(basename "$src") from $sz to $aligned bytes (U-Boot SHA1 needs 4-byte aligned segments)"
	fi
}

build_bootimg() {
	local out="$1" ramdisk="$2" cmdline="$3"
	do_kernel
	do_resource
	local work="$OUT/bootimg"
	mkdir -p "$work"
	pad4_copy "$OUT/Image" "$work/kernel.img"
	pad4_copy "$ramdisk" "$work/ramdisk.img"
	pad4_copy "$BOOT/resource.img" "$work/second.img"
	python3 "$TOOLS/mkbootimg_rk.py" "$out" \
		"$work/kernel.img" "$work/ramdisk.img" "$work/second.img" "$cmdline"
	log "built $out ($(stat -c '%s' "$out") bytes, cmdline: $cmdline)"
}

do_bootimg() {
	do_initramfs
	build_bootimg "$BOOT/boot_debian.img" "$BOOT/initramfs_debian.cpio.gz" "$BOOT_CMDLINE"
}

do_bootimg_bringup() {
	do_initramfs
	build_bootimg "$BOOT/boot_full.img" "$BOOT/initramfs_boot.cpio.gz" "$BOOT_CMDLINE_FULL"
}

do_rootfs_ext4() {
	[ -d "$ROOTFS_DIR" ] || die "rootfs dir not found: $ROOTFS_DIR"
	local out="$DEBIAN/rootfs.ext4"
	local tmp="$DEBIAN/.rootfs.ext4.tmp.$$"
	local app_mb files min_mb size_mb
	app_mb=$(du --apparent-size -sm "$ROOTFS_DIR" | cut -f1)
	files=$(find "$ROOTFS_DIR" | wc -l)
	min_mb=$(( app_mb + files * 4 / 1024 + 48 ))
	min_mb=$(( min_mb * 105 / 100 ))
	size_mb="$ROOTFS_EXT4_SIZE_MB"
	if [ "$size_mb" -lt "$min_mb" ]; then
		warn "ROOTFS_EXT4_SIZE_MB=$size_mb too small; using ${min_mb}M"
		size_mb="$min_mb"
	fi
	rm -f "$tmp"
	log "building ext4 rootfs: ${size_mb}M from $ROOTFS_DIR"
	if [ "$(id -u)" -eq 0 ]; then
		"$MKE2FS" -q -t ext4 -L mushipad-rootfs -E root_owner=0:0 -d "$ROOTFS_DIR" -F "$tmp" "${size_mb}M"
	elif [ "$(stat -c '%u' "$ROOTFS_DIR/etc/passwd")" = "0" ] && sudo -n true 2>/dev/null; then
		sudo -n "$MKE2FS" -q -t ext4 -L mushipad-rootfs -E root_owner=0:0 -d "$ROOTFS_DIR" -F "$tmp" "${size_mb}M"
	else
		fakeroot -- bash -c '
			set -e
			chown -R 0:0 "$1"
			chown -R 1000:1000 "$1/home/mushi" 2>/dev/null || true
			"$4" -q -t ext4 -L mushipad-rootfs -E root_owner=0:0 -d "$1" -F "$2" "$3"
		' _ "$ROOTFS_DIR" "$tmp" "${size_mb}M" "$MKE2FS"
	fi
	mv -f "$tmp" "$out"
	log "built $out ($(stat -c '%s' "$out") bytes)"
}

do_rootfs_tar() {
	[ -d "$ROOTFS_DIR" ] || die "rootfs dir not found: $ROOTFS_DIR"
	local out="$DEBIAN/rootfs.tar"
	local outgz="$DEBIAN/rootfs.tar.gz"
	local tmp="$DEBIAN/.rootfs.tar.tmp.$$"
	rm -f "$tmp"
	log "building rootfs tar/rootfs.tar.gz from $ROOTFS_DIR"
	tar --numeric-owner --owner=0 --group=0 --sort=name -C "$ROOTFS_DIR" -cf "$tmp" .
	mv -f "$tmp" "$out"
	gzip -9 -n -c "$out" > "$outgz"
	log "built $out ($(stat -c '%s' "$out") bytes) and $outgz ($(stat -c '%s' "$outgz") bytes)"
}

do_rootfs_squashfs() {
	[ -d "$ROOTFS_DIR" ] || die "rootfs dir not found: $ROOTFS_DIR"
	command -v mksquashfs >/dev/null 2>&1 || die "mksquashfs not installed"
	local out="$DEBIAN/rootfs.squashfs"
	local tmp="$DEBIAN/.rootfs.squashfs.tmp.$$"
	rm -f "$tmp"
	log "building squashfs rootfs (-comp $ROOTFS_SQUASHFS_COMP -all-root)"
	mksquashfs "$ROOTFS_DIR" "$tmp" -noappend -all-root -comp "$ROOTFS_SQUASHFS_COMP" >/dev/null
	mv -f "$tmp" "$out"
	log "built $out ($(stat -c '%s' "$out") bytes)"
}

do_rootfs() {
	do_rootfs_ext4
	do_rootfs_tar
	do_rootfs_squashfs
}

do_verify() {
	local rc=0
	if [ -f "$BOOT/boot_debian.img" ] || [ -f "$BOOT/boot_full.img" ]; then
		for img in "$BOOT/boot_debian.img" "$BOOT/boot_full.img"; do
			[ -f "$img" ] || continue
			python3 "$TOOLS/verify_bootimg.py" "$img" || rc=1
		done
	else
		warn "no boot images to verify"
	fi
	for f in "$BOOT/initramfs_boot.cpio.gz" "$BOOT/initramfs_debian.cpio.gz"; do
		if [ -f "$f" ]; then
			gzip -t "$f" || { warn "corrupt gzip: $f"; rc=1; }
		fi
	done
	if [ -f "$DEBIAN/rootfs.ext4" ]; then
		"$MKE2FS" -n "$DEBIAN/rootfs.ext4" >/dev/null 2>&1 || { warn "mke2fs check failed: rootfs.ext4"; rc=1; }
		[ "$(dumpe2fs -h "$DEBIAN/rootfs.ext4" 2>/dev/null | awk -F: '/Filesystem volume name/{gsub(/^ +/,"",$2);print $2}')" = "mushipad-rootfs" ] \
			|| { warn "rootfs.ext4 label mismatch"; rc=1; }
	fi
	if [ -f "$DEBIAN/rootfs.tar.gz" ]; then
		gzip -t "$DEBIAN/rootfs.tar.gz" || { warn "corrupt gzip: rootfs.tar.gz"; rc=1; }
	fi
	if [ "$rc" -eq 0 ]; then
		log "verify OK"
	else
		die "verify failed"
	fi
}

do_clean() {
	rm -rf "$OUT"
	log "removed $OUT"
}

cmd="${1:-help}"
shift || true
case "$cmd" in
	help|-h|--help) usage ;;
	kernel) do_kernel ;;
	kernel-build) do_kernel_build ;;
	install-dts) do_install_dts ;;
	initramfs) do_initramfs ;;
	resource) do_resource ;;
	bootimg) do_bootimg ;;
	bootimg-bringup) do_bootimg_bringup ;;
	rootfs-gnome)
		MODULES_TREE="${MODULES_TREE:-$OUT/kernel-build/modules-stage}" \
			"$DEBIAN/build-rootfs-gnome.sh"
		;;
	rootfs-ext4) do_rootfs_ext4 ;;
	rootfs-tar) do_rootfs_tar ;;
	rootfs-squashfs) do_rootfs_squashfs ;;
	rootfs)
		do_rootfs
		;;
	all)
		do_bootimg
		do_bootimg_bringup
		do_rootfs
		;;
	verify) do_verify ;;
	clean) do_clean ;;
	*) die "unknown target '$cmd' (try ./build.sh help)" ;;
esac
