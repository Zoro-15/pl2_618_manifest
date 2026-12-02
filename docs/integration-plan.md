# Integration plan

Goal: a LineageOS 24 build for tissot that boots the 6.18 port kernel with
the ROM's own ramdisk and first-stage init, with no runtime patching. Each
change the port's diag `/init` (`scripts/initramfs-diag/init.c`) or its
packaging (`porting/logging/package-diag-boot.py`) makes at boot becomes a
build-time change in the device tree or SELinux policy instead.

Edits live on branch `ack-6.18` in `device/xiaomi/tissot` and
`device/xiaomi/msm8953-common` (see `LOG.md` for the commits).

Status key: `todo`, `done` (edited in the tree), `verified` (shown on a
device boot, with the log named in `LOG.md`), `drop` (diag only, not carried).

## 1. Kernel wiring

| Item | Port behaviour | Device tree change | Status |
|---|---|---|---|
| Kernel image | `build-kernel.sh` builds `out/arch/arm64/boot/Image.gz-dtb` (appended DTB), Clang/LLVM with Rust (`CONFIG_RUST=y`) | Lineage's inline kernel build cannot do Rust. Use `TARGET_FORCE_PREBUILT_KERNEL := true` + `TARGET_PREBUILT_KERNEL` pointing at a staged `Image.gz-dtb`; keep `TARGET_KERNEL_SOURCE` for headers | done |
| Kernel source path | `kernel/xiaomi/msm8953` -> missing `oc-test` | Repoint at `/home/kurision/development/kernel/ack-kgsl-618`. Headers come from `headers_install` on that tree | done |
| gpt-utils BSG | `device.mk` forced the 4.19 `scsi/ufs/ioctl.h` path | Revert 03bb728 so libgptutils uses `scsi/scsi_bsg_ufs.h` (tissot 51a9b8a) | done |
| uapi headers | Evo X HALs were built against 4.19 headers and run on 6.18 | Generated from 6.18. The tree has `msm_kgsl.h`, `msm_mdp.h`, `msm_ion.h`, the camera `*-legacy.h`; `msm_audio.h` and `msm_ipa.h` are not in `include/uapi`. Expect HAL build failures to show which headers are missing | todo |
| Modules | 24 entries in `porting/tools/ack-modules.load` (CAF audio `*_dlkm.ko` + USB Wi-Fi), loaded by `/init` from `/ack-modules` before Android init | `BOARD_VENDOR_KERNEL_MODULES` (staged `.ko` files) + `BOARD_VENDOR_KERNEL_MODULES_LOAD`, loaded from `/vendor/lib/modules`. Audio loads later than on the port; check the sound card still binds | done |
| Firmware in ramdisk | `/lib/firmware` in the ramdisk carries ADSP, Venus and other blobs for probes that run before `/vendor` mounts; WCNSS NV is built in (`CONFIG_EXTRA_FIRMWARE`) | Copy the same blobs into the boot ramdisk (`$(TARGET_COPY_OUT_RECOVERY)/root/lib/firmware`, since `BOARD_USES_RECOVERY_AS_BOOT := true`). List from the port ramdisk | done |

## 2. Kernel command line (`BoardConfigCommon.mk`)

Port image cmdline (run618-87):
`androidboot.hardware=qcom loop.max_part=7 buildvariant=user ignore_loglevel printk.time=1 androidboot.force_normal_boot=1 rcupdate.rcu_cpu_stall_timeout=10 softlockup_panic=1 hung_task_panic=1 printk.devkmsg=on console=ttynull ramoops.reset_capture=1 pstore.backend=ramoops mdss_mdp_cold_boot=1 panic=60 androidboot.bootdevice=7824900.sdhci firmware_class.path=/lib/firmware,/vendor/firmware,/vendor/firmware_mnt/image androidboot.boot_devices=soc@0/7824900.sdhci`

| Token | Decision | Status |
|---|---|---|
| `androidboot.boot_devices=soc/7824900.sdhci` | change to `soc@0/7824900.sdhci` (6.18 DT path) | done |
| `firmware_class.path=...` | add | done |
| `androidboot.force_normal_boot=1` | add. The 4.19 kernel handled the bootloader's `skip_initramfs`; ACK does not. Side effect: recovery boots normal Android. Revisit | done |
| `printk.devkmsg=on`, `pstore.backend=ramoops`, `ramoops.reset_capture=1` | add for log capture | done |
| `mdss_mdp_cold_boot=1` | add (port's MDSS needs it; confirm in kernel source before relying on it) | done |
| `softlockup_panic`, `hung_task_panic`, `panic=60`, `ignore_loglevel`, `console=ttynull`, `buildvariant=user` | diag; leave out at first | drop |
| `msm_rtb.filter`, `ehci-hcd.park` | 4.19 only; harmless, remove later | todo |

## 3. Storage and boot device

| Item | Port behaviour (`init.c`) | Device tree change | Status |
|---|---|---|---|
| `/dev/block/bootdevice` | `guard_bootdevice` creates it -> `/dev/block/platform/soc@0/7824900.sdhci` | Should come from first-stage init's `androidboot.boot_devices` with the corrected path. Verify on boot | todo |
| Legacy wait path | symlink `platform/soc/7824900.sdhci` so a vendor wait on the 4.19 path returns | Find the vendor rc `wait` on `platform/soc/${ro.boot.bootdevice}` and change it to `soc@0` | done |
| fstab userdata | protected fstab drops the ext4 `/data` line with `formattable` | Drop it from `tissot/rootdir/etc/fstab.qcom`: if f2fs failed to mount on 6.18, `formattable` would let fs_mgr format `/data` | done |
| fstab modem masks | `dmask=227,fmask=337` -> `222,333` so the kernel firmware loader can read the MSS images | Same edit in `tissot/rootdir/etc/fstab.qcom` | done |
| Block device contexts | `/dev/block/platform/soc/7824900.sdhci/...` -> `soc@0/7824900.sdhci` | `msm8953-common/sepolicy/vendor/file_contexts` lines 2-11, plus the vendor blobs' contexts | done |
| `config` (FRP) ueventd rule | `guard_config_ueventd`: `platform/soc/7824900.sdhci/by-name/config` -> `soc@0` | `msm8953-common/rootdir/etc/ueventd.qcom.rc` | done |

## 4. Properties and services

| Item | Port behaviour | Device tree change | Status |
|---|---|---|---|
| USB controller | `vendor.usb.controller=7000000.dwc3` -> `7000000.usb` | `msm8953-common/vendor.prop:188`. Check `vendor.usb.device=7000000.ssusb` too | done |
| qrtr-ns | service override with `capabilities NET_BIND_SERVICE NET_ADMIN`; policy `allow qrtr self:capability net_admin` | Override in a device-tree vendor rc, plus the policy rule | done |
| MSS start | `harvest_modem_firmware`: after `/vendor/firmware_mnt` mounts and rmt_storage is ready, write `start` to the remoteproc whose firmware contains `mba` | A vendor init service (small script) triggered on rmt_storage running; it needs policy to write the remoteproc `state` | done |
| dataqti crash loop | stopped on start | Disable in the device tree if it still loops | todo |
| flags_health_check crashing action | removed | Only needed while vendor services crash-loop; re-check | todo |
| ro.debuggable / ro.secure | patched in every prop file | `userdebug` build does it | drop |
| USB diag gadget g1, logdump recorder, early logcat, display gate | diagnostics | not carried | drop |

## 5. SELinux (`msm8953-common/sepolicy/vendor`)

From `porting/policy/port-genfs-kgsl.cil` and the relabel worker:

| Rule | Status |
|---|---|
| genfscon `soc@0/1c00000.gpu/kgsl/kgsl-3d0` -> `sysfs_kgsl` | done |
| genfscon per-device `wakeup` dirs -> `sysfs_wakeup` (9 paths in the CIL; the runtime walk covers every `wakeupN` up to depth 9, so the list may be incomplete) | done |
| `allow qrtr self:capability net_admin` | done |
| `allow hal_bluetooth_qti self:qipcrtr_socket create` | done |
| `allow kernel vendor_file:system firmware_load`, `allow kernel firmware_file:system firmware_load` | done |
| genfscon `soc@0/f2d00000.qcom,rmtfs_sharedmem/uio` -> `sysfs_uio_file` | done |
| genfscon `soc@0/1d00000.qcom,vidc/video4linux`, `soc@0/1b0c000.qcom,cci/video4linux` -> `sysfs_graphics` | done |
| genfscon `soc@0/78b6000.i2c/i2c-2/2-0045/leds`, `/devices/platform/leds/leds` -> `sysfs_leds` | done |
| `allow kernel sysfs ...`, `allow kernel firmware_file:file read` | for the diag init's child; replace with the MSS start service's own rules | drop |
| The rest of `genfs_contexts` uses 4.19 `soc/...` paths (spmi, bcl, mss subsys, venus, cci, ...). Port each to its 6.18 path from `ls -Z` on a 6.18 boot and AVC denials | todo |
| Vendor `file_contexts` sysfs regexes: `soc/...sdhci/mmc_host` -> `soc@0/...` (the port overlay rewrote them; see the diff in `LOG.md`) | todo |

## 6. Build host

| Item | Status |
|---|---|
| Soong analysis completes with 16 GB + 31 GB swap (`scripts/analysis-probe.sh`) | todo |
| If not: larger NVMe swapfile, or `out/` on the NVMe `Games` partition | todo |
