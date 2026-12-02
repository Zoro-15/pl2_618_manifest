# Building LineageOS 24 for tissot (6.18 kernel, Virtual A/B)

This builds the ROM the way it's built here: LineageOS 24.0 (Android 17),
the 6.18 port kernel as a prebuilt, dynamic partitions with Virtual A/B
compression. The result is a full OTA zip that installs from recovery, or
from **Settings → System → Updater → Local update** on an earlier build.

> **The phone must be repartitioned first.** The `lineageos-24-dynpart`
> device trees build a `super` image. On a stock, Treble, 4 GB or reclaim
> layout they don't fit. Read [dynamic-partitions.md](dynamic-partitions.md)
> and use [partition-tool](../partition-tool/README.md) before flashing.

## 1. Host

| | Used here | Minimum that worked |
|---|---|---|
| CPU | i7-9750H, 6C/12T | |
| RAM | 16 GB | 16 GB **plus** about 60 GB swap. Soong analysis of Android 17 needs well over 16 GB |
| Disk | ext4 on NVMe, about 460 GB partition | Source about 205 GB, plus out/ and ccache. An HDD works but analysis gets much slower once it swaps |
| OS | Arch-based (Omarchy) | any distro that builds AOSP |

### Host constraints (16 GB RAM)

- Swap used here: 15.4 GB zram + 15.4 GB `/swap/swapfile` + 32 GB and
  48 GB swapfiles on the build partition. The last two aren't in fstab;
  after a reboot, run `sudo swapon -p -1 ~/android/swapfile ~/android/swapfile2`.
- systemd-oomd kills `app.slice` cgroups at 90% swap used. Start builds
  outside it: `systemd-run --user --scope --slice=losbuild -- <build command>`.
- Keep the tree and `out/` on a fast disk, not an HDD. Analysis misses its
  caches badly once RAM is full.
- [`scripts/prune-tree.sh`](../scripts/prune-tree.sh) hides projects
  tissot never builds from Soong. That cut analysis memory before the swap
  was added; it isn't needed with the swap above.

## 2. Source

```sh
mkdir -p ~/android/lineageos && cd ~/android/lineageos
repo init -u https://github.com/LineageOS/android.git -b lineage-24.0 --git-lfs
mkdir -p .repo/local_manifests
cp /path/to/this/repo/local_manifests/tissot.xml .repo/local_manifests/
repo sync -c -j8 --no-tags
```

[`local_manifests/tissot.xml`](../local_manifests/tissot.xml) adds:

| Path | Repository | Branch |
|---|---|---|
| `device/xiaomi/tissot` | kurision/device_xiaomi_tissot | `lineageos-24-dynpart` |
| `device/xiaomi/msm8953-common` | kurision/device_xiaomi_msm8953-common | `lineageos-24-dynpart` |
| `vendor/xiaomi/msm8953-common` | kurision/vendor_xiaomi_msm8953-common | `lineageos-24` |
| `vendor/xiaomi/tissot` | Evolution-X-Devices/vendor_xiaomi_tissot | `cnb` |
| `hardware/xiaomi` | Evolution-X-Devices/hardware_xiaomi | `cnb` |
| `kernel/xiaomi/msm8953` | kurision/tissot-kernel-port | `6.18-lts` (headers only) |

The device trees started from Evolution-X-Devices. Their history shows
every change made for 6.18 and for Virtual A/B.

`repo` sometimes leaves the WebView APKs as Git LFS pointers, and the build
then fails. Fetch them:

```sh
for a in arm64 arm; do git -C external/chromium-webview/prebuilt/$a lfs pull; done
```

## 3. Patches outside the device trees

Apply these after every `repo sync` (each `git apply` from the tree root):

| Patch | Apply in | Why |
|---|---|---|
| [`vendor-lineage-drop-arm64-sigcontext.patch`](../patches/vendor-lineage-drop-arm64-sigcontext.patch) | `vendor/lineage` | 32-bit camera and display code picked up arm64 `asm/sigcontext.h` from the 6.18 headers |
| [`hardware-qcom-caf-msm8953-display-gralloc-libion-6.18.patch`](../patches/hardware-qcom-caf-msm8953-display-gralloc-libion-6.18.patch) | `hardware/qcom-caf/msm8953/display` | gralloc links libion on 6.18 |
| [`frameworks-base-hwui-round-partial-update-damage.patch`](../patches/frameworks-base-hwui-round-partial-update-damage.patch) | `frameworks/base` | HWUI rounds partial-update damage to `ro.hwui.damage_align`; fixes MDSS partial-update artifacts |
| [`build-soong-package-vendor-modules-in-system-vendor.patch`](../patches/build-soong-package-vendor-modules-in-system-vendor.patch) | `build/soong` | only for the old non-super layout (vendor inside system). Not needed on dynpart |
| [`build-soong-SOONG_BUILD_GOGC.patch`](../patches/build-soong-SOONG_BUILD_GOGC.patch) | `build/soong` | optional: lets `SOONG_BUILD_GOGC` tune soong_build's memory use on small hosts |

```sh
git -C vendor/lineage apply /path/to/this/repo/patches/vendor-lineage-drop-arm64-sigcontext.patch
# ...and so on for each row
```

## 4. Kernel

The kernel is built outside the Android build, because it needs Rust,
then staged into the tree as a prebuilt.

```sh
git clone -b 6.18-lts https://github.com/kurision/tissot-kernel-port ~/development/kernel/ack-kgsl-618
cd ~/development/kernel/ack-kgsl-618
porting/tools/build-kernel.sh myrun      # clang + Rust; see the header of the script
```

The run writes `porting/artifacts/snapshot60/kdir-myrun/Image.gz-dtb`, the
modules in load order under `modules-myrun/`, and `myrun-build.status`.
The kernel repo's CI releases are AnyKernel zips for the older port
setup: `Image.gz-dtb` plus the modules inside a ramdisk.
`stage-kernel.sh` expects the `build-kernel.sh` output layout above, so
building the kernel yourself is the supported route.

### Ramdisk firmware

The 6.18 kernel loads ADSP, Venus and WCNSS before `/vendor` mounts, so
these files go into the boot ramdisk. They come from the phone's modem
partition (the files here matched it byte for byte):

```sh
mkdir -p ~/tissot-fw/wlan/prima
adb pull /vendor/firmware_mnt/image/. /tmp/fw-image
cp /tmp/fw-image/{adsp,venus,wcnss}.* ~/tissot-fw/
adb pull /vendor/firmware/wlan/prima/WCNSS_qcom_wlan_nv.bin ~/tissot-fw/wlan/prima/
```

You need 33 files: `adsp.mdt` + `adsp.b00`–`b14`, `venus.mdt` +
`b00`–`b04`, `wcnss.mdt` + its `bNN` files, and the WLAN NV.

### Stage

```sh
FIRMWARE_DIR=~/tissot-fw KERNEL_REPO=~/development/kernel/ack-kgsl-618 \
  scripts/stage-kernel.sh myrun ~/android/lineageos
```

This writes `device/xiaomi/tissot-kernel/`: the image, the modules,
`modules.load`, the firmware copy list, a `BoardConfigKernel.mk` the device
tree includes, and `STAGED` with the hashes. Re-run it after every kernel
build.

## 5. Build

```sh
cd ~/android/lineageos
export SKIP_ABI_CHECKS=true USE_CCACHE=1 CCACHE_EXEC=/usr/bin/ccache
source build/envsetup.sh
breakfast tissot userdebug
m -j10 --skip-soong-tests bacon
```

The output is `out/target/product/tissot/lineage-24.0-<date>-UNOFFICIAL-tissot.zip`.
On this host the first full build took several hours (mostly analysis under
swap), and an incremental build after a policy change takes about 9 minutes.

Keep the environment the same between builds. Soong re-runs the full
analysis when any variable it reads changes (`SKIP_ABI_CHECKS`,
`ALLOW_MISSING_DEPENDENCIES`, `BUILD_USERNAME`, the tree path).
[`scripts/build-probe.sh`](../scripts/build-probe.sh) fixes them and also
logs memory pressure.

### Release keys (optional)

A test-key build works, but an OTA between test-key builds and release-key
builds fails signature checks. To sign with your own keys, generate them in
`vendor/lineage-priv/keys` (LineageOS wiki, *Signing builds*), never commit
them, and Format Data once when you first switch between key sets.

## 6. Install

**First time, after repartitioning:** follow *8. Flash sequence as
performed* in [dynamic-partitions.md](dynamic-partitions.md). In short: boot
the 6.18 OrangeFox or the ROM's recovery, flash the zip, then Format Data.

**Updates:** copy the zip to `/sdcard/Download` and use **Settings → System →
Updater → Local update**. It installs to the inactive slot as a Virtual A/B
snapshot. Reboot, and the merge finishes in the background (about 1 minute
here). `adb shell snapshotctl dump` shows `Update state: merging`, then `none`.

## 7. SELinux

Builds still boot with `androidboot.selinux=permissive` (set in
`device/xiaomi/msm8953-common/BoardConfigCommon.mk`), until a full boot,
including an OTA boot, logs zero denials. To list what's left:

```sh
adb shell dmesg | grep 'avc:  denied'
```

Permissive logs only the first denial of each kind, so fix, rebuild and look
again.
