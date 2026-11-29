#!/usr/bin/env bash
#
# Expose the LineageOS tree at /tmp/lineageos and mount the build output
# image over its out/. The build rejects source paths containing spaces,
# and the HDD mounts at ".../New Volume". Run once per boot, as root:
#   sudo scripts/mount-tree.sh
#
# out/ lives in an ext4 image file on the same NTFS volume: ntfs3 readdir
# can skip entries while files are deleted, which made the build's
# `rm -rf` of output directories fail with "Directory not empty".
set -euo pipefail
VOL="/run/media/kurision/New Volume"
SRC="$VOL/lineageos"
IMG="$VOL/lineageos-out.ext4"
DST=/tmp/lineageos
[ -d "$SRC/.repo" ] || { echo "error: $SRC not found (is the HDD mounted?)" >&2; exit 1; }
if findmnt -n "$DST" >/dev/null; then
	echo "$DST already mounted"
else
	mkdir -p "$DST"
	mount --bind "$SRC" "$DST"
	echo "mounted $SRC at $DST"
fi
if [ -f "$IMG" ]; then
	if findmnt -n "$DST/out" >/dev/null; then
		echo "$DST/out already mounted"
	else
		mkdir -p "$DST/out"
		mount -o loop,noatime "$IMG" "$DST/out"
		echo "mounted $IMG at $DST/out"
	fi
fi
