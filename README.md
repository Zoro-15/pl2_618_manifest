# LineageOS 24 on the Xiaomi Mi A1 (tissot) with Linux 6.18

LineageOS 24.0 (Android 17) for the Xiaomi Mi A1, running the
[android17-6.18 port kernel](https://github.com/kurision/tissot-kernel-port)
instead of the 4.9/4.19 vendor kernels. The phone uses dynamic partitions
with Virtual A/B compression, so updates install in the background to the
other slot.

This repository holds everything outside the device trees: build guide,
partition tool, patches for other projects, the scripts used here, and the
full development log.

**Status (2026-12-02):** the port works. It boots to the home screen with
release-signed builds; OTAs from Settings → Updater → Local update install
and merge in both slot directions. SELinux is still permissive while the
last denials are fixed.

## Start here

| You want to | Read |
|---|---|
| Build the ROM | [docs/building.md](docs/building.md) |
| Repartition your phone for it (required) | [docs/dynamic-partitions.md](docs/dynamic-partitions.md), then [partition-tool/](partition-tool/README.md) |
| Go back to stock, Treble, 4 GB or reclaim layout | [partition-tool/](partition-tool/README.md) |
| See why something is the way it is | [LOG.md](LOG.md), dated entries with evidence |
| See how the port's runtime fixes became device-tree changes | [docs/integration-plan.md](docs/integration-plan.md) |

> **Warning.** Repartitioning rewrites the GPT and erases `userdata`. Back up
> your partitions (the guide shows how) and keep a working recovery and
> fastboot. A mistake can leave the phone needing EDL.

## Repository layout

| Path | What |
|---|---|
| [`docs/building.md`](docs/building.md) | Sync, patches, kernel staging, build, install, SELinux status |
| [`docs/dynamic-partitions.md`](docs/dynamic-partitions.md) | From the stock GPT to `super` + Virtual A/B: partition maps, every tree change, flashing steps, OTA test |
| [`docs/integration-plan.md`](docs/integration-plan.md) | Every runtime change the port's diagnostic `/init` made, and where it went in the device tree |
| [`partition-tool/`](partition-tool/README.md) | Recovery zips that convert the GPT between any two known layouts, tested on disk images |
| [`local_manifests/tissot.xml`](local_manifests/tissot.xml) | repo manifest for the device, vendor, hardware and kernel trees |
| [`patches/`](patches) | Changes to LineageOS/AOSP projects that aren't in the device trees (apply after `repo sync`) |
| [`scripts/`](scripts) | Kernel staging, timed build probes, tree pruning |
| [`extras/zram-recomp/`](extras/zram-recomp/README.md) | Optional zram idle-page zstd recompression, not part of the ROM |
| [`LOG.md`](LOG.md) | The development log, oldest first |

## Related repositories

| Repository | Branch | Role |
|---|---|---|
| [kurision/tissot-kernel-port](https://github.com/kurision/tissot-kernel-port) | `6.18-lts` | the kernel (ACK android17-6.18 + MSM8953 support) |
| [kurision/device_xiaomi_tissot](https://github.com/kurision/device_xiaomi_tissot) | `lineageos-24-dynpart` | device tree |
| [kurision/device_xiaomi_msm8953-common](https://github.com/kurision/device_xiaomi_msm8953-common) | `lineageos-24-dynpart` | common device tree and SELinux policy |
| [kurision/vendor_xiaomi_msm8953-common](https://github.com/kurision/vendor_xiaomi_msm8953-common) | `lineageos-24` | vendor blobs (with a netmgrd fix for 6.x) |

The `lineageos-24` device-tree branches are the earlier non-super builds,
for phones still on the old layout. The device trees and vendor blobs
started from [Evolution-X-Devices](https://github.com/Evolution-X-Devices).

## Scripts

| Script | Use |
|---|---|
| `scripts/stage-kernel.sh <run> [tree]` | Copy a finished kernel build (image, modules in load order, ramdisk firmware) into `device/xiaomi/tissot-kernel/`. `KERNEL_REPO=`, `FIRMWARE_DIR=` or `FIRMWARE_IMAGE=` |
| `scripts/build-probe.sh [target] [variant]` | Timed build of one target with memory-pressure sampling into `logs/`. `LOS=`, `JOBS=`, `CCACHE_DIR=`, `SOONG_BUILD_GOGC=` |
| `scripts/prune-tree.sh apply\|undo\|status` | Hide directories tissot never builds from Soong, to cut analysis memory (see LOG 2026-11-28) |
| `partition-tool/build.sh` | Build the GPT conversion zips into `partition-tool/out/` |
| `partition-tool/test/run_matrix.sh` | Test every layout pair on disk images |

## What isn't here

- Build logs and boot captures (`logs/`, about 120 MB, gitignored). `LOG.md`
  quotes the parts that matter.
- Images, zips and partition backups: they are device-specific and some
  hold per-device data (`persist`, `modemst`, IMEI).
- Signing keys.
- Vendor firmware. You copy it from your own phone (see the build guide).

## Working on this

New sessions resume from the bottom of `LOG.md`. The host notes (16 GB
RAM, swapfiles, systemd-oomd slice) are under *Host constraints* in the
[build guide](docs/building.md).
