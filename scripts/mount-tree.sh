#!/usr/bin/env bash
#
# Expose the LineageOS tree at /tmp/lineageos. The build rejects source
# paths containing spaces, and the HDD mounts at ".../New Volume". Run once
# per boot, as root:  sudo scripts/mount-tree.sh
set -euo pipefail
SRC="/run/media/kurision/New Volume/lineageos"
DST=/tmp/lineageos
[ -d "$SRC/.repo" ] || { echo "error: $SRC not found (is the HDD mounted?)" >&2; exit 1; }
if findmnt -n "$DST" >/dev/null; then
	echo "$DST already mounted"
	exit 0
fi
mkdir -p "$DST"
mount --bind "$SRC" "$DST"
echo "mounted $SRC at $DST"
