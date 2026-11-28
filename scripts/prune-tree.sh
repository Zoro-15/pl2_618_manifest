#!/usr/bin/env bash
#
# Hide parts of the source tree that a tissot phone image never builds
# (test suites, other SoCs' HALs, emulator/automotive/Pixel trees, NFC
# stacks) from the build's file finder.
#
#   usage: prune-tree.sh apply|undo|status [tree]
#
# How it works: the Soong finder stops at any directory holding a
# `.find-ignore` file (build/soong/ui/build/finder.go, pruneFiles). Pruned
# directories are neither walked on the HDD nor parsed and analysed.
#
# Requires ALLOW_MISSING_DEPENDENCIES=true for the build (build-probe.sh
# sets it when markers are present). With it, a dependency on a pruned
# module is recorded as missing (build/blueprint/context.go,
# discoveredMissingDependencies) and only fails if that module is built,
# so a wrong entry here fails the build loudly instead of being silent.
#
# The markers are untracked files inside each project; `repo sync` leaves
# them alone. Do not apply while a build is analysing: new files change
# directory mtimes the running build has already recorded.
set -euo pipefail

TREE=${2:-/tmp/lineageos}
[ -d "$TREE/build/soong" ] || { echo "error: no tree at $TREE" >&2; exit 1; }

# One directory per line. Keep in sync with LOG.md when changed.
DIRS=(
	cts
	platform_testing
	test
	device/google/cuttlefish
	device/google/cuttlefish_vmm
	device/google/cuttlefish_prebuilts
	device/google/trout
	device/google/sdv
	device/google/atv
	device/generic/car
	device/generic/goldfish
	hardware/qcom-caf/sm8850
	hardware/qcom-caf/sm8750
	hardware/qcom-caf/sm8650
	hardware/qcom-caf/sm8550
	hardware/qcom-caf/sm8450
	hardware/qcom-caf/sm8450-6.6
	hardware/qcom-caf/sm8350
	hardware/qcom-caf/sm8250
	hardware/qcom-caf/sm8150
	hardware/qcom-caf/sdm660
	hardware/nxp
	hardware/st
)

case ${1:-} in
apply)
	for d in "${DIRS[@]}"; do
		if [ -d "$TREE/$d" ]; then
			: > "$TREE/$d/.find-ignore"
		else
			echo "skip (absent): $d"
		fi
	done
	echo "pruned ${#DIRS[@]} directories (build with ALLOW_MISSING_DEPENDENCIES=true)"
	;;
undo)
	for d in "${DIRS[@]}"; do
		rm -f "$TREE/$d/.find-ignore"
	done
	echo "markers removed"
	;;
status)
	n=0
	for d in "${DIRS[@]}"; do
		if [ -e "$TREE/$d/.find-ignore" ]; then
			echo "pruned  $d"
			n=$((n + 1))
		else
			echo "active  $d"
		fi
	done
	echo "$n of ${#DIRS[@]} pruned"
	[ "$n" -gt 0 ]
	;;
*)
	echo "usage: $0 apply|undo|status [tree]" >&2
	exit 2
	;;
esac
