#!/bin/bash
# Populate gitignored local build dependencies from an existing RK3576 SDK
# checkout (the reference SDK this MushiPad port was developed on).
#
# Populates:
#   prebuilts/gcc/linux-x86/aarch64/gcc-arm-10.3-2021.07-x86_64-aarch64-none-linux-gnu
#   kernel-6.1/                      (clean Rockchip Linux 6.1 source)
#   board/mushipad-pro/debian/upstream/linaro-trixie-gnome-alip-*.tar.gz
#
# Usage: scripts/setup-local-deps.sh [/path/to/RK3576_Linux6.1_BL01_v1.2.0]
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SRC="${1:-/home/igni/Downloads/RK3576_Linux6.1_BL01_v1.2.0}"
TC_NAME="gcc-arm-10.3-2021.07-x86_64-aarch64-none-linux-gnu"
TC_REL="prebuilts/gcc/linux-x86/aarch64/$TC_NAME"
BASE_TAR="linaro-trixie-gnome-alip-20260722-1.tar.gz"

[ -d "$SRC" ] || { echo "reference RK3576 SDK not found: $SRC" >&2; exit 1; }

if [ ! -x "$ROOT/$TC_REL/bin/aarch64-none-linux-gnu-gcc" ]; then
	echo "[setup] installing bundled cross toolchain from $SRC/$TC_REL"
	mkdir -p "$ROOT/prebuilts/gcc/linux-x86/aarch64"
	cp -a "$SRC/$TC_REL" "$ROOT/prebuilts/gcc/linux-x86/aarch64/"
fi

if [ ! -d "$ROOT/kernel-6.1" ]; then
	echo "[setup] extracting clean Rockchip Linux 6.1 source"
	mkdir -p "$ROOT/kernel-6.1"
	if git -C "$SRC" rev-parse --git-dir >/dev/null 2>&1 && \
	   git -C "$SRC" cat-file -e HEAD:kernel-6.1 2>/dev/null; then
		git -C "$SRC" archive HEAD kernel-6.1 | tar -x -C "$ROOT/kernel-6.1" --strip-components=1
	else
		cp -a "$SRC/kernel-6.1/." "$ROOT/kernel-6.1/"
		make -C "$ROOT/kernel-6.1" ARCH=arm64 mrproper >/dev/null
	fi
fi

mkdir -p "$ROOT/board/mushipad-pro/debian/upstream"
if [ ! -f "$ROOT/board/mushipad-pro/debian/upstream/$BASE_TAR" ] && \
   [ -f "$SRC/debian/$BASE_TAR" ]; then
	echo "[setup] linking GNOME rootfs base tarball"
	ln -f "$SRC/debian/$BASE_TAR" "$ROOT/board/mushipad-pro/debian/upstream/$BASE_TAR" 2>/dev/null || \
		cp -a "$SRC/debian/$BASE_TAR" "$ROOT/board/mushipad-pro/debian/upstream/$BASE_TAR"
fi

echo "[setup] done"
