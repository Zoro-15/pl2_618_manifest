#!/bin/bash
# Run every target zip against an image of every known layout, plus
# negative cases. Image FILES only; the bundled ARM sgdisk runs under
# qemu-arm (binfmt_misc) inside bwrap, with blkshim.py answering the
# block-size ioctls (see ../README.md).
#   test/run_matrix.sh <scratch dir> [source ...]
#   GPT_BASE   dir with gpt_primary.bin + gpt_backup.bin dumped from your
#              phone (any known layout); the images are built from it
#   GPT_SUPER  optional: the same dump taken after repartitioning to
#              super; enables the round-trip tests
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
TOOL=$(dirname "$HERE")
OUT=$TOOL/out
BASE=${GPT_BASE:?set GPT_BASE to a GPT dump directory}
G="python3 -I $HERE/gpttool.py"
W=${1:?scratch dir}; shift
mkdir -p "$W"
LAYOUTS="stock treble-system treble-userdata 4gb 4gb-treble-system 4gb-treble-userdata reclaim super"
SOURCES=${*:-"$LAYOUTS dual-boot"}
pass=0; fail=0
ok() { echo "PASS: $1"; pass=$((pass + 1)); }
ko() { echo "FAIL: $1"; fail=$((fail + 1)); }

run() { # run <img> <target> <zip>; output prefixed, returns exit code
	rm -rf "$W/tmp"; mkdir -p "$W/tmp"
	GPT_DISK=$1 GPT_TMP=$W/tmp timeout 900 \
		bwrap --unshare-pid --dev-bind / / --proc /proc -- \
		python3 -I "$HERE/blkshim.py" "$1" \
		sh "$TOOL/update-binary" 3 1 "$3" </dev/null \
		| sed -n 's/^ui_print \(..*\)/   | \1/p' > "$W/log"
	rc=${PIPESTATUS[0]}
	grep -E 'Current layout|ERROR|Done:' "$W/log"
	return $rc
}

for s in $SOURCES; do
	p52=""; case $s in reclaim|super|4gb-treble-userdata) p52=--p52-empty ;; esac
	$G make "$BASE/gpt_primary.bin" "$BASE/gpt_backup.bin" $s "$W/src.img" $p52 || { ko "make $s"; continue; }
	for t in $LAYOUTS; do
		cp --sparse=always "$W/src.img" "$W/work.img"
		echo "== $s -> $t"
		run "$W/work.img" "$t" "$OUT/tissot-gpt-to-$t.zip"; rc=$?
		if [ "$s" = "$t" ]; then
			[ $rc -ne 0 ] && $G unchanged "$W/src.img" "$W/work.img" && ok "$s -> $t refused (same layout)" || ko "$s -> $t should refuse"
		elif [ $rc -eq 0 ] && $G check "$W/src.img" "$W/work.img" "$t"; then
			ok "$s -> $t"
		else
			ko "$s -> $t (exit $rc)"; cat "$W/log"
		fi
	done
done

if [ -z "${*:-}" ] && [ -n "${GPT_SUPER:-}" ]; then
	echo "== round trip: real super table -> every layout -> super"
	for t in stock 4gb-treble-userdata reclaim; do
		rm -f "$W/rt.img"
		truncate -s $((122142720 * 512)) "$W/rt.img"
		P=$GPT_SUPER
		dd if=$P/gpt_primary.bin of="$W/rt.img" conv=notrunc status=none
		dd if=$P/gpt_backup.bin of="$W/rt.img" bs=512 seek=$((122142720 - 33)) conv=notrunc status=none
		cp --sparse=always "$W/rt.img" "$W/rt0.img"
		run "$W/rt.img" $t "$OUT/tissot-gpt-to-$t.zip" >/dev/null && $G check "$W/rt0.img" "$W/rt.img" $t >/dev/null &&
		cp --sparse=always "$W/rt.img" "$W/rt1.img" &&
		run "$W/rt.img" super "$OUT/tissot-gpt-to-super.zip" >/dev/null && $G check "$W/rt1.img" "$W/rt.img" super >/dev/null &&
		$G roundtrip "$W/rt0.img" "$W/rt.img" && ok "phone super -> $t -> super: same table except super's GUID" || ko "round trip via $t"
	done

	echo "== negative cases (must refuse, image unchanged)"
	for m in persist-moved unknown-name outside-region odd52 no-system_b; do
		$G make "$BASE/gpt_primary.bin" "$BASE/gpt_backup.bin" treble-userdata "$W/neg.img" --p52-empty --mutate $m
		cp --sparse=always "$W/neg.img" "$W/neg0.img"
		echo "== mutate $m -> super"
		run "$W/neg.img" super "$OUT/tissot-gpt-to-super.zip"; rc=$?
		[ $rc -ne 0 ] && $G unchanged "$W/neg0.img" "$W/neg.img" && ok "refused $m" || ko "refused $m"
	done
	for t in /dev/mmcblk0 /dev/block/mmcblk0 /dev/null "$W/missing.img"; do
		out=$(GPT_DISK=$t GPT_TMP=$W/tmp sh "$TOOL/update-binary" 3 1 "$OUT/tissot-gpt-to-super.zip" </dev/null); rc=$?
		[ $rc -ne 0 ] && ok "refused target $t" || ko "refused target $t"
	done
fi
echo "== summary: $pass passed, $fail failed"
[ $fail -eq 0 ]
