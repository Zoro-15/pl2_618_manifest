#!/usr/bin/env bash
#
# Run the build's analysis phase only (Soong + Kati, `m nothing`) for
# lineage_tissot and sample memory pressure alongside it. This answers
# "does the build graph fit on this machine" before committing hours to a
# full build.
#
#   usage: analysis-probe.sh [variant]      (default: userdebug)
#
# Needs the tree mounted at /tmp/lineageos (sudo scripts/mount-tree.sh).
# Writes logs/<UTC time>-analysis.log (build output) and
# logs/<UTC time>-analysis-mem.log (every 30 s: MemAvailable, swap used,
# /proc/pressure/memory).
set -uo pipefail

NOTES=$(cd "$(dirname "$0")/.." && pwd)
LOS=/tmp/lineageos
VARIANT=${1:-userdebug}
findmnt -n "$LOS" >/dev/null || { echo "error: $LOS is not mounted; run sudo scripts/mount-tree.sh" >&2; exit 1; }

stamp=$(date -u +%Y%m%dT%H%M%SZ)
log=$NOTES/logs/$stamp-analysis.log
mem=$NOTES/logs/$stamp-analysis-mem.log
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
	m --skip-soong-tests nothing
) > "$log" 2>&1
rc=$?
echo "rc=$rc elapsed=$(( $(date +%s) - start ))s" | tee -a "$log"
echo "log: $log"
echo "mem: $mem"
exit $rc
