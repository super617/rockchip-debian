#!/bin/bash
# Build the MushiPad Pro Debian 13 GNOME rootfs (full Linaro GNOME base +
# MushiPad overlay) and pack it as the p11 ext4 image (2560 MiB).
#
# Ported from the RK3576 SDK Debian rootfs chain:
#   debian/linaro-trixie-gnome-alip-20260722-1.tar.gz
#     + MushiPad overlay (users/gdm/adbd/wifi/bt/touch/panfrost/firmware)
#     + extra trixie packages
#   -> mke2fs -d -> board/mushipad-pro/debian/rootfs.ext4
#
# Usage:
#   ./board/mushipad-pro/debian/build-rootfs-gnome.sh          # build from existing rootfs/
#   FRESH=1 ./board/mushipad-pro/debian/build-rootfs-gnome.sh  # extract base tarball first
set -euo pipefail

DEBIAN="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOTFS="${ROOTFS_DIR:-$DEBIAN/rootfs}"
BASE_TAR="${BASE_TAR:-$DEBIAN/upstream/linaro-trixie-gnome-alip-20260722-1.tar.gz}"
OUT_IMG="${OUT_IMG:-$DEBIAN/rootfs.ext4}"
SIZE_MB="${ROOTFS_EXT4_SIZE_MB:-2560}"
SUDO="sudo -n"
[ "$(id -u)" -eq 0 ] && SUDO=""

log() { printf '[rootfs-gnome] %s\n' "$*"; }
die() { printf '[rootfs-gnome] ERROR: %s\n' "$*" >&2; exit 1; }
run() { if [ -n "$SUDO" ]; then $SUDO "$@"; else "$@"; fi; }

[ -f "$BASE_TAR" ] || die "base tarball missing: $BASE_TAR"
[ -d "$DEBIAN/overlay" ] || die "overlay missing: $DEBIAN/overlay"

if [ "${FRESH:-0}" = "1" ]; then
	log "extracting full GNOME base from $BASE_TAR"
	run rm -rf "$ROOTFS"
	run mkdir -p "$ROOTFS"
	run tar -xzf "$BASE_TAR" -C "$ROOTFS" --strip-components=1 --exclude='binary/dev/*'
	run mkdir -p "$ROOTFS"/{dev,proc,sys,run,tmp}
	run chmod 1777 "$ROOTFS/tmp" "$ROOTFS/var/tmp" "$ROOTFS/run"
fi
[ -d "$ROOTFS/etc" ] || die "rootfs staging missing: $ROOTFS (use FRESH=1)"

# Device nodes in staging (needed by dpkg/apt inside chroot; initramfs later mounts devtmpfs).
if [ ! -c "$ROOTFS/dev/null" ]; then
	run mkdir -p "$ROOTFS/dev"
	while read -r name type major minor; do
		run rm -f "$ROOTFS/dev/$name"
		run mknod -m 666 "$ROOTFS/dev/$name" "$type" "$major" "$minor"
	done <<'EOF'
null c 1 3
zero c 1 5
full c 1 7
random c 1 8
urandom c 1 9
tty c 5 0
console c 5 1
ptmx c 5 2
EOF
fi

# Network + apt sources inside chroot.
run rm -f "$ROOTFS/etc/resolv.conf"
printf 'nameserver 8.8.8.8\n' | run tee "$ROOTFS/etc/resolv.conf" >/dev/null
printf 'deb https://deb.debian.org/debian trixie main contrib non-free-firmware\n' \
	| run tee "$ROOTFS/etc/apt/sources.list" >/dev/null

if [ "${SKIP_APT:-0}" != "1" ]; then
	log "installing extra trixie packages in chroot"
	printf '#!/bin/sh\nexit 101\n' | run tee "$ROOTFS/usr/sbin/policy-rc.d" >/dev/null
	run chmod +x "$ROOTFS/usr/sbin/policy-rc.d"
	run mount --bind /proc "$ROOTFS/proc"
	run mount --bind /sys "$ROOTFS/sys"
	run mount --bind /dev "$ROOTFS/dev"
	trap 'run umount "$ROOTFS/dev" 2>/dev/null || true; run umount "$ROOTFS/sys" 2>/dev/null || true; run umount "$ROOTFS/proc" 2>/dev/null || true' EXIT
	run chroot "$ROOTFS" env DEBIAN_FRONTEND=noninteractive apt-get update
	run chroot "$ROOTFS" env DEBIAN_FRONTEND=noninteractive \
		apt-get -y --no-install-recommends --no-upgrade install \
		adbd xinput iio-sensor-proxy gnome-shell-extension-desktop-icons-ng \
		wireless-regdb network-manager-gnome gnome-tweaks fonts-noto-cjk
	run umount "$ROOTFS/dev"
	run umount "$ROOTFS/sys"
	run umount "$ROOTFS/proc"
	trap - EXIT
	run rm -f "$ROOTFS/usr/sbin/policy-rc.d"
fi

# Compiled modules are gitignored; stage them from a built kernel tree.
MODULES_TREE="${MODULES_TREE:-${KERNEL_DIR:-}}"
install_extra_modules() {
	local mdir="$ROOTFS/usr/lib/modules/6.1.118-rt36/extra"
	local pair src dst missing=0
	run mkdir -p "$mdir/panfrost"
	for pair in \
		drivers/net/wireless/rockchip_wlan/rkwifi/bcmdhd/bcmdhd.ko:$mdir/bcmdhd.ko \
		drivers/gpu/drm/panfrost/panfrost.ko:$mdir/panfrost/panfrost.ko \
		drivers/gpu/drm/drm_shmem_helper.ko:$mdir/panfrost/drm_shmem_helper.ko \
		drivers/gpu/drm/scheduler/gpu-sched.ko:$mdir/panfrost/gpu-sched.ko; do
		src="${pair%%:*}"
		dst="${pair#*:}"
		[ -f "$dst" ] && continue
		if [ -n "$MODULES_TREE" ] && [ -f "$MODULES_TREE/$src" ]; then
			run cp -f "$MODULES_TREE/$src" "$dst"
		else
			missing=1
		fi
	done
	if [ -z "$MODULES_TREE" ] || [ ! -f "$MODULES_TREE/drivers/input/touchscreen/hxchipset/himax_mmi.ko" ]; then
		: # HX83102 is built-in in the working 6.1 config; module is optional
	elif [ ! -f "$mdir/himax_mmi.ko" ]; then
		run cp -f "$MODULES_TREE/drivers/input/touchscreen/hxchipset/himax_mmi.ko" "$mdir/himax_mmi.ko"
	fi
	if [ "$missing" -ne 0 ]; then
		die "compiled kernel modules missing; build them and set KERNEL_DIR/MODULES_TREE to the kernel tree (see README)"
	fi
}
install_extra_modules

if ! run chroot "$ROOTFS" getent passwd 1000 >/dev/null 2>&1; then
	log "creating user mushi (uid 1000)"
	run useradd --root "$ROOTFS" --uid 1000 --user-group \
		--groups adm,tty,dialout,cdrom,audio,video,plugdev,input,render,netdev \
		--create-home --shell /bin/bash --comment Mushi mushi
	printf 'mushi:mushi\n' | run chroot "$ROOTFS" chpasswd
fi

# Custom config, userspace helpers, firmware and kernel modules.
log "applying MushiPad overlay"
run cp -a --remove-destination "$DEBIAN/overlay/." "$ROOTFS/"

# Trim docs/help/man, non-en/zh locales and apt caches so the image fits p11 (2.5 GiB).
if [ "${KEEP_DOCS:-0}" != "1" ]; then
	log "trimming docs/locales/apt caches"
	run rm -rf "$ROOTFS/var/lib/apt/lists/"* "$ROOTFS/var/cache/apt/archives/"* \
		"$ROOTFS/var/cache/apt/"*.bin "$ROOTFS/var/cache/man/"* \
		"$ROOTFS/usr/share/doc/"* "$ROOTFS/usr/share/help/"* "$ROOTFS/usr/share/man/"* \
		"$ROOTFS/SHA256SUMS"
	for d in "$ROOTFS"/usr/share/locale/*; do
		b="$(basename "$d")"
		case "$b" in
			en|en_*|en@*|zh_CN|zh_TW|zh_HK|zh@*) ;;
			*) run rm -rf "$d" ;;
		esac
	done
fi

run chown -R 0:0 "$ROOTFS"
[ -d "$ROOTFS/home/mushi" ] && run chown -R 1000:1000 "$ROOTFS/home/mushi"
run chroot "$ROOTFS" depmod -a 6.1.118-rt36
run chroot "$ROOTFS" ldconfig

log "packing $OUT_IMG (${SIZE_MB}M)"
run rm -f "$OUT_IMG"
run mke2fs -q -t ext4 -L mushipad-rootfs -E root_owner=0:0 -d "$ROOTFS" -F "$OUT_IMG" "${SIZE_MB}M"
run e2fsck -fn "$OUT_IMG" >/dev/null
log "built $OUT_IMG ($(stat -c '%s' "$OUT_IMG") bytes)"
