#!/bin/sh
# Copy the adb-usb addon tree into a Debian staging rootfs (offline).
set -eu

BASE="$(cd "$(dirname "$0")" && pwd)"
TARGET="${1:-$BASE/../rootfs}"

if [ ! -d "${TARGET}/etc" ] || [ ! -d "${TARGET}/usr/lib" ]; then
	echo "ERROR: ${TARGET} does not look like a Debian rootfs" >&2
	exit 1
fi

chmod 0755 "${BASE}/rootfs/usr/local/sbin/mushipad-adb-gadget"
chmod 0755 "${BASE}/rootfs/usr/lib/android-sdk/platform-tools/adbd"

cp -a "${BASE}/rootfs/." "${TARGET}/"

ln -sfn /usr/lib/systemd/system/adbd.service \
	"${TARGET}/etc/systemd/system/multi-user.target.wants/adbd.service"

echo "Installed adb-usb addon into ${TARGET}"
echo "Next: rebuild rootfs.squashfs (do not overwrite an in-use image) and flash."
