#!/bin/sh
# Offline verification for the adb-usb addon (no target device, no flashing).
set -eu

BASE="$(cd "$(dirname "$0")" && pwd)"
ROOTFS="${ROOTFS:-$BASE/../rootfs}"
fail() { echo "FAIL: $*" >&2; exit 1; }

echo "== 1. addon files =="
for f in \
	rootfs/usr/lib/android-sdk/platform-tools/adbd \
	rootfs/usr/lib/aarch64-linux-gnu/android/libbase.so.0 \
	rootfs/usr/lib/aarch64-linux-gnu/android/liblog.so.0 \
	rootfs/usr/lib/aarch64-linux-gnu/android/libcutils.so.0 \
	rootfs/usr/lib/aarch64-linux-gnu/android/libcrypto.so.0 \
	rootfs/usr/lib/aarch64-linux-gnu/android/libssl.so.0 \
	rootfs/usr/lib/aarch64-linux-gnu/libbrotlicommon.so.1 \
	rootfs/usr/lib/aarch64-linux-gnu/libbrotlidec.so.1 \
	rootfs/usr/lib/aarch64-linux-gnu/libbrotlienc.so.1 \
	rootfs/usr/lib/aarch64-linux-gnu/libprotobuf.so.32 \
	rootfs/usr/local/sbin/mushipad-adb-gadget \
	rootfs/usr/lib/systemd/system/adbd.service \
	rootfs/etc/systemd/system/multi-user.target.wants/adbd.service; do
	[ -e "$BASE/$f" ] || [ -L "$BASE/$f" ] || fail "missing $f"
done
[ "$(readlink "$BASE/rootfs/etc/systemd/system/multi-user.target.wants/adbd.service")" = "/usr/lib/systemd/system/adbd.service" ] || fail "bad adbd.service enable symlink"

echo "== 2. package checksums =="
if [ -f "$BASE/packages/SHA256SUMS" ]; then
	( cd "$BASE/packages" && sha256sum -c SHA256SUMS >/dev/null ) || fail "deb checksum mismatch"
fi

echo "== 3. script syntax =="
sh -n "$BASE/rootfs/usr/local/sbin/mushipad-adb-gadget" || fail "gadget script syntax"
sh -n "$BASE/install-into-rootfs.sh" || fail "install script syntax"

echo "== 4. systemd unit syntax =="
if command -v systemd-analyze >/dev/null 2>&1; then
	out="$(systemd-analyze verify "$BASE/rootfs/usr/lib/systemd/system/adbd.service" 2>&1 || true)"
	bad="$(printf '%s\n' "$out" | grep -E 'adbd\.service:.*(Unknown key|Invalid|Failed to parse|Missing)' || true)"
	[ -z "$bad" ] || { printf '%s\n' "$bad" >&2; fail "unit syntax error"; }
else
	echo "systemd-analyze not installed; skipped unit syntax check"
fi

echo "== 5. aarch64 binary deps via qemu-aarch64-static =="
[ -d "$ROOTFS/usr/lib" ] || fail "rootfs not found: $ROOTFS (set ROOTFS=...)"
command -v qemu-aarch64-static >/dev/null 2>&1 || fail "qemu-aarch64-static missing"

STAGE="$(mktemp -d /tmp/adbd-offline-test.XXXXXX)"
trap 'rm -rf "$STAGE"' EXIT INT TERM
cp -al "$ROOTFS"/. "$STAGE"/ 2>/dev/null || cp -a "$ROOTFS"/. "$STAGE"/
cp -a "$BASE/rootfs"/. "$STAGE"/

LIST="$(qemu-aarch64-static -L "$STAGE" "$STAGE/lib/ld-linux-aarch64.so.1" \
	--list "$STAGE/usr/lib/android-sdk/platform-tools/adbd" 2>&1)" || fail "ld.so --list failed"
if printf '%s\n' "$LIST" | grep -q 'not found'; then
	printf '%s\n' "$LIST" >&2
	fail "unresolved shared library"
fi
printf '%s\n' "$LIST" | sed 's/^/  /'

VER="$(qemu-aarch64-static -L "$STAGE" "$STAGE/usr/lib/android-sdk/platform-tools/adbd" --version)"
printf '%s\n' "$VER" | grep -q 'Android Debug Bridge Daemon version' || fail "adbd --version failed"
echo "  $VER"

echo "== 6. readelf architecture/interpreter =="
aarch64-linux-gnu-readelf -h "$BASE/rootfs/usr/lib/android-sdk/platform-tools/adbd" | \
	grep -q 'Machine:.*AArch64' || fail "adbd is not AArch64"
aarch64-linux-gnu-readelf -l "$BASE/rootfs/usr/lib/android-sdk/platform-tools/adbd" | \
	grep -q '/lib/ld-linux-aarch64.so.1' || fail "unexpected ELF interpreter"

echo "OFFLINE TEST: PASS"
