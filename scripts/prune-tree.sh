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
# A directory that defines a Soong plugin (bootstrap_go_package) whose
# module types are used outside the pruned set must stay visible:
# analysis then fails with 'unrecognized module type'.
DIRS=(
	# cts/ minus libs and build: cts/libs/json provides jsonlib, which
	# frameworks/base protologtool-lib (a host build tool) links.
	cts/apps
	cts/backported_fixes
	cts/common
	cts/development
	cts/flags
	cts/helpers
	cts/hostsidetests
	cts/suite
	cts/tests
	cts/tools
	# platform_testing is kept: SystemUI's PlatformComposeCore and
	# mechanics-compose need PlatformMotionTestingComposeValues from it.
	# test/ minus app_compat and vts-testcase: test/app_compat/csuite defines
	# the csuite_test module type that art/test and frameworks/base use, and
	# trusty/vendor/google/aosp/scripts lists a dirgroup in
	# test/vts-testcase/hal/treble/vintf/aidl (a path dependency, which
	# ALLOW_MISSING_DEPENDENCIES does not cover).
	test/catbox
	test/cts-root
	test/dittosuite
	test/mlts
	test/robolectric-extensions
	test/suite_harness
	test/vts
	device/google/cuttlefish
	device/google/cuttlefish_vmm
	device/google/cuttlefish_prebuilts
	device/google/trout
	device/google/sdv
	device/google/atv
	device/generic/car
	# device/generic/goldfish is kept: otatools needs its mk_combined_img.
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
