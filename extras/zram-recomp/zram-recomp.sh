#!/vendor/bin/sh
# Recompress zram pages left untouched for a whole interval with zstd.
# Any access clears a page's idle mark, so only cold pages pay zstd's
# slower swap-in. No threshold=: this zram rejects any result not below
# it, which skipped nearly every page.
Z=/sys/block/zram0

grep -q zstd $Z/recomp_algorithm 2>/dev/null || exit 0
echo all > $Z/idle
while sleep 600; do
	echo type=idle > $Z/recompress
	echo all > $Z/idle
done
