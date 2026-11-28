#!/usr/bin/env bash
#
# Build one target for lineage_tissot, timed, with memory pressure sampled
# alongside it.
#
#   usage: build-probe.sh [target] [variant]
#     target   default: nothing (Soong + Kati analysis only); e.g. bootimage
#     variant  default: userdebug
#   JOBS=n     parallel jobs for the compile phase (default 4: 16 GB RAM)
#
# Needs the tree mounted at /tmp/lineageos (sudo scripts/mount-tree.sh).
# Writes logs/<UTC time>-<target>.log (build output) and
# logs/<UTC time>-<target>-mem.log (every 30 s: MemAvailable, swap used,
# /proc/pressure/memory).
set -uo pipefail

NOTES=$(cd "$(dirname "$0")/.." && pwd)
LOS=/tmp/lineageos
TARGET=${1:-nothing}
VARIANT=${2:-userdebug}
JOBS=${JOBS:-4}
findmnt -n "$LOS" >/dev/null || { echo "error: $LOS is not mounted; run sudo scripts/mount-tree.sh" >&2; exit 1; }

stamp=$(date -u +%Y%m%dT%H%M%SZ)
log=$NOTES/logs/$stamp-$TARGET.log
mem=$NOTES/logs/$stamp-$TARGET-mem.log
mkdir -p "$NOTES/logs"

(
	while :; do
		avail=$(awk '/MemAvailable/{print int($2/1024)}' /proc/meminfo)
		swap=$(awk '/SwapTotal/{t=$2}/SwapFree/{f=$2}END{print int((t-f)/1024)}' /proc/meminfo)
		psi=$(head -1 /proc/pressure/memory)
		echo "$(date -u +%H:%M:%S) avail=${avail}M swap_used=${swap}M $psi"
		sleep 30
	done
) > "$mem" &
sampler=$!
trap 'kill $sampler 2>/dev/null' EXIT

cd "$LOS"
start=$(date +%s)
(
	set -e
	source build/envsetup.sh
	breakfast tissot "$VARIANT"
	echo "target=$TARGET variant=$VARIANT jobs=$JOBS"
	m -j"$JOBS" --skip-soong-tests "$TARGET"
) > "$log" 2>&1
rc=$?
echo "rc=$rc elapsed=$(( $(date +%s) - start ))s" | tee -a "$log"
echo "log: $log"
echo "mem: $mem"
exit $rc
