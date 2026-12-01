# LineageOS 24 for tissot on the 6.18 port kernel

Start here in a new session. This directory is the working record for
building LineageOS 24.0 (Android 17) for the Xiaomi Mi A1 (`tissot`) with
the android17-6.18 port kernel, and for moving what the port's diagnostic
ramdisk does at runtime into the ROM's device tree and SELinux policy.

| File | What it holds |
|---|---|
| `README.md` | This file: locations, current state, how to resume |
| `PLAN.md` | The integration plan: every runtime change the port's `/init` makes, and where it goes in the device tree |
| `LOG.md` | Dated log of what was done, found and decided, with evidence |
| `scripts/` | The tools used here (mount, build probes, kernel staging) |
| `logs/` | Build logs and probes (gitignored) |

This is a local Git repository with no remote. Commit to it as work
progresses so later sessions can follow the history.

## Locations

| What | Where |
|---|---|
| LineageOS source | `~/android/lineageos` (ext4 partition `nvme1n1p5`, label `android`, 457 GB, fstab mount) |
| Old HDD copy | `/run/media/kurision/New Volume/lineageos` (NTFS); keep until the SSD build is proven, then delete |
| Manifest | `lineage-24.0`, platform tag `android-17.0.0_r1` |
| Device trees | `device/xiaomi/{tissot,msm8953-common}`, from Evolution-X-Devices (not LineageOS) |
| Vendor blobs | `vendor/xiaomi/{tissot,msm8953-common}` |
| Kernel source (target) | `/home/kurision/development/kernel/ack-kgsl-618`, branch `6.18-lts` |
| Kernel build recipe | `porting/tools/build-kernel.sh` in that repo; outputs in its `out/` |
| Port's diag ramdisk init | `scripts/initramfs-diag/init.c` in the kernel repo |
| Port's SELinux fragment | `porting/policy/port-genfs-kgsl.cil` in the kernel repo |
| Latest port boot image | `porting/artifacts/snapshot60/boot-run618-87.img` (base ramdisk from `boot-run618-59.img`) |

## Current state (2026-11-28)

- Source is synced (205 GB used, 432 GB free on the HDD). Not verified that
  every project synced cleanly.
- `lineage_tissot.mk` has the Evolution X build-type and GApps lines
  removed (backup `lineage_tissot.mk.bak`).
- `kernel/xiaomi/msm8953` links to the 6.18 port repo. The kernel image,
  modules and ramdisk firmware are staged in `device/xiaomi/tissot-kernel/`
  by `scripts/stage-kernel.sh` (see its `STAGED` file).
- Device-tree changes are on branch `ack-6.18` in `device/xiaomi/tissot`
  and `device/xiaomi/msm8953-common`; `PLAN.md` tracks each item.
- No build has completed. The 2026-10-17 attempt stalled in Soong analysis
  under memory pressure (see `LOG.md`).
- Decision: kernel is the 6.18 port (`6.18-lts`), used as a prebuilt
  image plus modules, with headers generated from the 6.18 source.

## Host constraints

- i7-9750H, 6 cores / 12 threads, 16 GB RAM.
- Swap: 15.4 GB zram + 15.4 GB `/swap/swapfile` + 32 GB `~/android/swapfile` + 48 GB `~/android/swapfile2` (not in fstab; `sudo swapon -p -1 ~/android/swapfile ~/android/swapfile2` after a reboot).
- systemd-oomd kills app.slice cgroups at 90% swap used. Start builds outside it: `systemd-run --user --scope --slice=losbuild -- tmux new-session -d -s losbuild "..."`.
- Tree and `out/` live on the `android` ext4 partition (NVMe), not the root filesystem.
- Soong analysis of Android 17 needs well over 16 GB; expect it to swap.
  The HDD makes cache misses expensive once RAM is full.

## Resuming

1. Read `LOG.md` from the bottom up to the last entry.
2. Read `PLAN.md` for the open items.
3. Check the extra swapfile is on (`swapon --show`).
4. Run builds from `~/android/lineageos` (`scripts/build-probe.sh`).

## Scripts

| Script | Use |
|---|---|
| `scripts/mount-tree.sh` | Obsolete (HDD tree only): bind-mounted it at `/tmp/lineageos` |
| `scripts/stage-kernel.sh <run>` | Copy a status=0 `build-kernel.sh` run (image, modules, ramdisk firmware) into the tree |
| `scripts/build-probe.sh [target]` | Timed build of one target (default `nothing` = analysis only; e.g. `bootimage`) with memory-pressure sampling into `logs/`; `JOBS=n`, `CCACHE_DIR=`, `SOONG_BUILD_GOGC=`; fixes the build env so re-analysis isn't triggered by accident |
| `scripts/prune-tree.sh apply\|undo\|status` | Hide directories tissot never builds from Soong (`.find-ignore` markers); see LOG 2026-11-28 |
| `patches/build-soong-SOONG_BUILD_GOGC.patch` | Lets `SOONG_BUILD_GOGC` set soong_build's GC target (`git -C build/soong apply`) |
| `patches/vendor-lineage-drop-arm64-sigcontext.patch` | clean_headers.sh drops arm64 asm/sigcontext.h for 32-bit code (`git -C vendor/lineage apply`) |
| `patches/frameworks-base-hwui-round-partial-update-damage.patch` | HWUI rounds partial-update damage to `ro.hwui.damage_align` (`git -C frameworks/base apply`) |
| `patches/hardware-qcom-caf-msm8953-display-gralloc-libion-6.18.patch` | gralloc links libion on kernel 6.18 (`git -C hardware/qcom-caf/msm8953/display apply`) |

After rebuilding the kernel, re-run `stage-kernel.sh` with the new run name.

After `repo sync`: reapply the patches above, and run `git lfs pull` in
`external/chromium-webview/prebuilt/{arm64,arm}` (repo leaves the webview
APKs as LFS pointers, which breaks the build).
