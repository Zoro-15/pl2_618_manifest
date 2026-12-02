# Mi A1 (tissot): from fixed partitions to dynamic partitions with Virtual A/B

How I took my 2017 Android One phone, which launched with fixed
`system_a/b` partitions and no vendor partition, to LineageOS 24 (Android 17)
on a `super` partition with compressed Virtual A/B (VABC). It covers every
partition table along the way, what I changed in the trees and the kernel and
why, how I tested the repartition before it touched the phone, the exact
flash sequence I used, and a checklist for doing the same on another device.
Numbers such as sizes and timings are from my phone; yours may differ.

| | |
|---|---|
| Device | Xiaomi Mi A1 (tissot), msm8953, 62.5 GB eMMC, 122,142,720 sectors of 512 B |
| Result | `super` 6203 MiB, launch-style (not retrofit), VABC with lz4 and COW v3 |
| userdata | 55.09 GB (45.24 GB in October 2026, about the stock size again) |
| Flashed | 2026-12-02, slot A, release-keys, boot_completed in ~70 s |

## 0. Start here: other Mi A1 users

The zips used on this phone (sections 4 and 8) only accept the exact table
they were written for. If you have a Mi A1 and want the same result, or want
to go back, use the generic partition tool in
[`partition-tool/`](../partition-tool/README.md) in this repo. It's one script, with one
recovery zip per target layout:

| Zip | Layout |
|---|---|
| `tissot-gpt-to-stock.zip` | stock: 3 GiB system_a/b, no vendor |
| `tissot-gpt-to-treble-system.zip` | Tissot Manager Treble, system shrunk |
| `tissot-gpt-to-treble-userdata.zip` | Tissot Manager Treble, userdata shrunk |
| `tissot-gpt-to-4gb.zip` | `Xiaomi_mi_a1_4GB_System.zip` applied on stock |
| `tissot-gpt-to-4gb-treble-system.zip` | 4 GB zip applied on treble-system |
| `tissot-gpt-to-4gb-treble-userdata.zip` | 4 GB zip applied on treble-userdata (this phone in October) |
| `tissot-gpt-to-reclaim.zip` | 4 GiB system_a/b without the wasted 6 GiB |
| `tissot-gpt-to-super.zip` | dynamic partitions (this guide) |

Each zip accepts any of these layouts as its starting point, plus Tissot
Manager dual-boot and any other arrangement of the same entries. The only
condition: the fixed partitions (bootloaders, modem, EFS, boot, persist ...
logdump) must be at their stock sectors. It names the layout it found, keeps
each partition's type, GUID and slot attributes by name, writes everything
in one sgdisk call and verifies the result.

So the start for anyone is:

1. Back up your GPT with `dd` (two commands, see the tool's README). That
   backup is the only exact way back.
2. From any recovery with a root shell, flash `tissot-gpt-to-super.zip`.
3. Continue with step 4 of section 8 (fastbootd: format `/metadata`, flash
   super, set the slot, Format Data).

To go back later, flash the zip for the layout you want, for example
`-to-reclaim` or `-to-4gb-treble-userdata`, or `dd` your backup. Every
conversion erases userdata and the system/vendor/super contents.

The tool was tested on image files built from this phone's real GPT
(84 passed, 0 failed):

- every one of 9 source layouts to each of the 8 targets, checked by an
  independent parser;
- round trips from the phone's real super table to stock, 4 GB and reclaim
  and back;
- five malformed tables, all refused with the image unchanged.

It hasn't been run on a phone yet.

Contents:

0. [Start here: other Mi A1 users](#0-start-here-other-mi-a1-users)
1. [Partition tables](#1-partition-tables)
2. [How each table came about](#2-how-each-table-came-about)
3. [Device constraints that shaped the design](#3-device-constraints-that-shaped-the-design)
4. [The repartition zip](#4-the-repartition-zip)
5. [Testing on disk images](#5-testing-on-disk-images)
6. [Tree changes](#6-tree-changes)
7. [Kernel and recovery changes](#7-kernel-and-recovery-changes)
8. [Flash sequence as performed](#8-flash-sequence-as-performed)
9. [Verification](#9-verification)
10. [Rollback](#10-rollback)
11. [Gotchas](#11-gotchas)
12. [Doing this on your device](#12-doing-this-on-your-device)
13. [Still open](#13-still-open)

## 1. Partition tables

Each row is the same eMMC on one linear scale, sectors 0 to 36,000,000
(17.2 GiB), one character per 500,000 sectors (~244 MiB). Past the right edge
(`>`) everything is `userdata` up to sector 122,142,686. Rows A and B come
from Tissot Manager's source (see section 2); C, D and E come from GPT dumps
of the phone.

```
GiB           0       1.9     3.8     5.7     7.6     9.5     11.4    13.4    15.3   17.2
              |       |       |       |       |       |       |       |       |       |
A stock       FFSSSSSSSSSSSSsssssssssssssMMDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDD>
B treble      FFSSSSSSSSSSSSsssssssssssssMMVVvvvDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDD>
C 4GB zip     FF.........................MMVVvvvSSSSSSSSSSSSSSSSsssssssssssssssssDDDDD>
D reclaim     FFsssssssssssssssssVVvvv...MMSSSSSSSSSSSSSSSSDDDDDDDDDDDDDDDDDDDDDDDDDDD>
E super       FFPPPPPPPPPPPPPPPPPPPPPPPPPMMDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDD>

F  p1-p24: modem, bootloaders, TZ, DSP, EFS, splash, aboot, boot_a/b, devinfo (never moved)
M  p27-p48: persist, misc, keystore ... logdump (= /metadata) (never moved)
S  system_a      s  system_b      V  vendor_a      v  vendor_b
P  super (E also has the two 1 MiB system stubs at its start, too small to draw)
D  userdata      .  unallocated
```

### Inside `super` after the first flash (slot A)

```
super 6,504,316,928 B
[meta][system_a 1.08 GB][sys_ext 0.48][product_a 2.12 GB      ][vendor 0.43][ free ~2.4 GB          ]
  1 MiB                                 incl. 1.5 GiB for GApps               COW snapshots during OTA
```

Sizes from `fastboot getvar partition-size:*` in fastbootd:
system_a 0x401A7000, system_ext_a 0x1C7CA000, product_a 0x7E19E000,
vendor_a 0x19D2D000. The `_b` partitions are size 0: with Virtual A/B only one
real slot lives in super, and an update writes compressed copy-on-write
snapshots into the free space (then into `/data` through libfiemap if super is
full).

### Sector table for the moved entries

| # | Name | A stock | C Oct 2026 | D reclaim | E super |
|---|---|---|---|---|---|
| 25 | system_a | 1,185,792–7,477,247 | 17,007,634–25,396,241 | 14,551,040–22,939,647 | 1,187,840–1,189,887 (1 MiB stub) |
| 26 | system_b | 7,477,248–13,768,703 | 25,396,242–33,784,849 | 1,185,792–9,574,399 | 1,185,792–1,187,839 (1 MiB stub) |
| 50 | vendor_a → super | — | 14,550,032–15,778,832 | 9,574,400–10,803,199 | **super** 1,189,888–13,893,631 |
| 51 | vendor_b | — | 15,778,834–17,007,633 | 10,803,200–12,031,999 | deleted |
| 49 | userdata | 14,550,032–122,142,686 | 33,784,850– (45.24 GB) | 22,939,648– (50.79 GB) | 14,551,040– (55.09 GB) |
| 52 | (unnamed) | — | — | 0–0, zero GUID | deleted |

Unchanged neighbours: boot_b 1,052,672–1,183,743, devinfo 1,183,744–1,185,791,
persist 13,893,632–13,959,167, logdump 14,418,960–14,550,031.

## 2. How each table came about

### A. Stock

Android One A/B: two 3 GiB `system` slots between `devinfo` and `persist`, no
vendor partition (pre-Treble), `userdata` right after `logdump`. No dump of
this phone's stock table survives. The sectors come from the `constants.sh` of
CosmicDan's Tissot Manager (`android_device_xiaomi_tissot`,
`recovery/root/tissot_manager/`), which detects the stock table by them:

```sh
system_a_partstart=1185792      system_a_stock_partend=7477247
system_b_partstart=7477248      system_b_stock_partend=13768703
userdata_stock_partstart=14550032
```

They match what table C implies: the 6.06 GiB gap between `devinfo` and
`persist` is the old system space, and the first carved vendor partition
starts right after `logdump`. The 61 MiB between `system_b` and `persist`
(13,768,704–13,893,631) was unallocated in stock too.

### B. Treble vendor carve-out (Tissot Manager)

Tissot Manager, an Aroma tool in CosmicDan's TWRP, offered two Treble
layouts, plus a dual-boot variant of the second:

- **Shrink system:** each system slot gives up its last 600 MiB, giving
  system_a 1,185,792–6,248,447, vendor_a 6,248,448–7,477,247, system_b
  7,477,248–12,539,903 and vendor_b 12,539,904–13,768,703. Userdata stays
  stock.
- **Shrink userdata** (this phone): vendor_a 14,550,032–15,778,832 (1,228,801
  sectors), vendor_b 15,778,834–17,007,633 (1,228,800), userdata from
  17,007,634. The odd sizes and the one-sector gap at 15,778,833 are in its
  constants.
- **Dual-boot:** shrink userdata, then split userdata into `userdata_a` (p49)
  and `userdata_b` (p52). That may explain how this phone ended up with an
  entry 52, although ours carried no name and no sectors.

It created partitions with plain `sgdisk --new` and `--change-name`, so they
got sgdisk's default Linux data type GUID. On this phone, system, vendor and
userdata all have that type. The bootloader only looks at names.

### C. 4 GB system zip: the October 2026 layout (measured)

`Xiaomi_mi_a1_4GB_System.zip` deleted `system_a`, `system_b` and `userdata` and
recreated them:

```sh
sgdisk --delete=25 …; sgdisk --delete=26 …; sgdisk --delete=49 …
sgdisk --new 0:0:+4G --change-name=25:system_a …   # start 0 = largest free block
sgdisk --new 0:0:+4G --change-name=26:system_b …
sgdisk --new 0:0:0   --change-name=49:userdata …
```

A start of `0` means "the beginning of the largest free block". After the
deletes that was the old userdata area behind `vendor_b` (~51 GB), not the
6 GiB hole the old system slots left, so the hole stayed unallocated and
Android's storage screen counted it as "System". This only reproduces table C
exactly if B came before C.

### D. Reclaim, 2026-10-03 (measured)

`Xiaomi_mi_a1_reclaim_hole.zip` moved `system_b`, `vendor_a` and `vendor_b`
into the hole and started `userdata` right after `system_a`: +5.5 GB of
userdata. Names, numbers, type GUIDs, unique GUIDs and A/B attribute bits were
kept. Its design (exact-layout pre-checks, one sgdisk call, post-verification,
loop-device test mode) became the template for the super conversion.

Between October and December an empty entry 52 appeared: no name, sectors
0–0, zero unique GUID, boot type GUID `20117F86-…`. A slot switch on the phone
left it byte-identical, so neither the bootloader nor the boot HAL writes it.
Its origin is unknown.

### E. Super, 2026-12-02 (measured)

Everything between the end of `devinfo` and the start of `persist` became one
partition (entry 50 renamed `super`), apart from two 1 MiB `system` stubs the
bootloader still needs. Entries 51 and 52 were deleted, and `userdata` starts
on the first 1 MiB boundary after `logdump`. Userdata ends up within 0.5 MiB of
its stock size, while system, system_ext, product, vendor and an OTA snapshot
area all fit where stock had just the two system slots.

## 3. Device constraints that shaped the design

- **LK (aboot) looks up `system` by name** to build its `root=`/`dm=`
  arguments, so `system_a`/`system_b` stay as 1 MiB stubs with their original
  GUIDs and slot attributes. The QTI boot HAL's slot-switch list
  (`AB_PTN_LIST` in gpt-utils) still flips them, and skips the missing
  `vendor_a/b`.
- **Recovery-as-boot, no vendor_boot.** One `boot` image per slot carries the
  first-stage ramdisk and recovery. LK passes `skip_initramfs` on a normal boot
  and omits it for recovery. That decides which VABC product makefile works
  (section 6), and first-stage tools (`snapuserd`, `e2fsck`) must land in
  `recovery/root/first_stage_ramdisk`.
- **Launch-style, not retrofit.** The table is rewritten anyway, so `super` is
  one real partition holding its own LP metadata. Retrofit (metadata spread over
  the old `system_a/b`) would have kept the hole and the 600 MiB vendor limit.
- **`/metadata` already existed.** `logdump` (64 MiB) was already `/metadata`
  for FBE. Virtual A/B keeps its snapshot state there. It needs
  `fastboot format:ext4 logdump` once.
- **Type GUIDs move on slot switches.** `boot`/`modem` type GUIDs and
  attributes trade places between `_a` and `_b` whenever the active slot
  changes. A script must read them from the disk at write time.
- **Size budget.** Content-sized ext4 images are ~2.5 GiB (system 1.08 GB,
  system_ext 0.48, vendor 0.43, product 0.6 + 1.5 GiB reserve). With VAB one
  slot lives in super, leaving ~2.4 GB for compressed COW. Plain A/B dynamic
  partitions would need two full slots.

## 4. The repartition zip

`~/development/kernel/tissot_super_zip/Xiaomi_mi_a1_super_repartition.zip`
(sha256 `957d6e03…f303`): a recovery zip whose `update-binary` is a shell
script driving the bundled static ARM `sgdisk` 0.8.10.2 (the binary the 4 GB
zip shipped).

1. **Refuse anything unexpected.** eMMC must be exactly 122,142,720 sectors;
   the five changed entries and their four neighbours (`boot_b`, `devinfo`,
   `persist`, `logdump`) must sit exactly at the "before" sectors. A second run,
   the October layout or another phone abort before writing.
2. **Parse `--verify`; don't trust its exit code.** This sgdisk exits 0 even
   when it finds problems. Before writing, the only accepted finding is entry
   52's "Main partition table overlaps the first partition by 34 blocks", and
   only while 52 is exactly the empty 0–0 zero-GUID entry in both GPT copies.
3. **One sgdisk invocation**, so a failing operation means nothing is written:

   ```sh
   sgdisk \
     --delete=52 --delete=51 --delete=50 --delete=49 --delete=25 --delete=26 \
     --new=26:1185792:1187839    --change-name=26:system_b \
         --typecode=26:$T26 --partition-guid=26:$G26 --attributes=26:=:$A26 \
     --new=25:1187840:1189887    --change-name=25:system_a \
         --typecode=25:$T25 --partition-guid=25:$G25 --attributes=25:=:$A25 \
     --new=50:1189888:13893631   --change-name=50:super \
         --typecode=50:0FC63DAF-8483-4772-8E79-3D69D8477DE4 --partition-guid=50:R \
     --new=49:14551040:122142686 --change-name=49:userdata \
         --typecode=49:$T49 --partition-guid=49:$G49 --attributes=49:=:$A49 \
     /dev/block/mmcblk0
   # $T/$G/$A = type GUID, unique GUID, attributes read from the disk just before
   ```

4. **Check that the write happened.** sgdisk can print "Aborting write" and
   still exit 0, so the script greps its log and re-reads both GPT headers.
5. **Post-verify everything:** positions and names of changed entries and
   neighbours; GUIDs, types and attributes of p25, p26, p49; super's type, new
   GUID and attributes; p51 gone; entry 52 all-zero in both copies; `--verify`
   fully clean. On a mismatch it prints "do not reboot" and the rollback.
6. Only then reboot to recovery.

`super` starts on a 1 MiB boundary (sector 1,189,888 = 581 MiB) and is
12,703,744 sectors = 6,504,316,928 B, which becomes
`BOARD_SUPER_PARTITION_SIZE`. The 0.5 MiB before `userdata` is alignment slack.

## 5. Testing on disk images

Before it ran on the eMMC, the zip ran 17 times against sparse 62.5 GB image
files carrying the phone's real GPT (both copies from a `dd` dump), with the
**bundled ARM sgdisk** under `qemu-arm-static` (`test/run_tests.sh`):

- **Positive run:** exit 0. An independent Python GPT parser
  (`test/gptcheck.py`, no sgdisk) confirmed: only entries 25, 26, 49, 50, 51,
  52 changed; header and array CRC32s valid, both copies identical; protective
  MBR unchanged; nothing non-zero written outside the two GPT areas; no
  overlaps; super exactly fills stub end to `persist`.
- **Negative runs, all refused with the image unchanged:** entry 52 with one
  non-zero name byte; a second run on the converted image; the October layout;
  `/dev/mmcblk0`, `/dev/block/mmcblk0` and a symlink to it as test target;
  `/dev/null`, `/dev/zero`, a missing file.

Running a 2016 static Android binary on a desktop needed two workarounds:

- Its bionic stores the mutex owner TID in 16 bits and deadlocks when the host
  TID is above 65535: run it under `bwrap --unshare-pid` for small PIDs.
- It reads regular-file sizes as 32-bit (62.5 GB shows as 16 EiB): a ptrace
  helper (`test/blkshim.py`) answers `BLKGETSIZE`, `BLKGETSIZE64` and
  `BLKSSZGET` for the image the way the kernel does for a loop device.

On the phone the script also has a loop-device test mode
(`SUPER_DISK=/dev/block/loopN SUPER_TMP=…`) that refuses anything resolving to
`mmcblk*` and never reboots.

## 6. Tree changes

Branch `dynpart` in both device trees, on top of `ack-6.18` (the 6.18 kernel
port branch). Builds from `dynpart` only boot on the super layout, and the old
`ack-6.18` images no longer fit the repartitioned phone.

### device/xiaomi/tissot

| Commit | Subject | Files |
|---|---|---|
| `c341b18` | tissot: switch to dynamic partitions with Virtual A/B compression | BoardConfig.mk, device.mk, rootdir/etc/fstab.qcom |
| `8553f4c` | tissot: add the AIDL fastboot HAL for fastbootd | device.mk |
| `3ea6169` | tissot: leave room in product for flashed GApps | BoardConfig.mk |

BoardConfig.mk:

```make
AB_OTA_PARTITIONS += boot product system system_ext vendor

BOARD_SUPER_PARTITION_SIZE := 6504316928           # 12703744 sectors, 6203 MiB
BOARD_SUPER_PARTITION_GROUPS := xiaomi_dynamic_partitions
BOARD_XIAOMI_DYNAMIC_PARTITIONS_SIZE := 6500122624  # super - 4 MiB
BOARD_XIAOMI_DYNAMIC_PARTITIONS_PARTITION_LIST := product system system_ext vendor
BOARD_BUILD_SUPER_IMAGE_BY_DEFAULT := true          # out/…/super.img for the first flash

BOARD_SYSTEMIMAGE_FILE_SYSTEM_TYPE := ext4          # likewise SYSTEM_EXT, PRODUCT, VENDOR
TARGET_COPY_OUT_PRODUCT := product                  # likewise SYSTEM_EXT, VENDOR

BOARD_PRODUCTIMAGE_PARTITION_RESERVED_SIZE := 1610612736  # (3ea6169) room for GApps
BOARD_EXT4_SHARE_DUP_BLOCKS := false                      # (3ea6169) keep images writable
```

- No `BOARD_SUPER_PARTITION_METADATA_DEVICE` / `BLOCK_DEVICES`: both default
  to `super` (launch-style), so no `androidboot.super_partition` on the cmdline.
- The group may take all of super except the LP metadata. With VAB there is one
  real slot (`check_partition_sizes.py`), so the group is not halved. 4 MiB
  covers 3 metadata slots × 64 KiB × 2 copies plus geometry and alignment.
- Previously vendor, product and system_ext were folded into `system.img` and
  the physical `vendor_a/b` partitions were unused. odm stays inside vendor.
  The build keeps the `/system/vendor -> /vendor` symlink, so old
  `/system/vendor/bin/…` service paths still work.

device.mk:

```make
PRODUCT_USE_DYNAMIC_PARTITIONS := true
$(call inherit-product, $(SRC_TARGET_DIR)/product/virtual_ab_ota/android_t_baseline.mk)
PRODUCT_VIRTUAL_AB_COMPRESSION_METHOD := lz4
PRODUCT_VIRTUAL_AB_COW_VERSION := 3      # launch API 25 would default to v2

PRODUCT_PACKAGES += e2fsck_ramdisk snapuserd_ramdisk snapuserd.recovery
PRODUCT_PACKAGES += android.hardware.fastboot-service.example_recovery fastbootd  # (8553f4c)
```

Why `android_t_baseline.mk`:

- `compression.mk` / `compression_with_xor.mk` inherit
  `launch_with_vendor_ramdisk.mk` (`snapuserd.vendor_ramdisk`), which needs a
  `vendor_boot` tissot doesn't have.
- `launch.mk` is legacy uncompressed VAB with large COW.
- `compression_retrofit.mk` / `retrofit.mk` are for retrofit devices.

The baseline sets `ro.virtual_ab.*` and installs system `snapuserd`. The
ramdisk copies are added by hand: with recovery-as-boot, ramdisk modules
install into `recovery/root/first_stage_ramdisk`, where first-stage init finds
`/system/bin/snapuserd` after switching root. `e2fsck_ramdisk` makes the
`check` flag on `/metadata` actually run fsck in first stage. The AIDL example
fastboot HAL runs as `hal_fastboot_default` in recovery and is enough for
fastbootd to flash logical partitions.

rootdir/etc/fstab.qcom (also the recovery and first-stage fstab):

```
system      /system      ext4  ro,barrier=1,discard  wait,slotselect,logical,first_stage_mount
system_ext  /system_ext  ext4  ro,barrier=1,discard  wait,slotselect,logical,first_stage_mount
product     /product     ext4  ro,barrier=1,discard  wait,slotselect,logical,first_stage_mount
vendor      /vendor      ext4  ro,barrier=1,discard  wait,slotselect,logical,first_stage_mount
/dev/block/by-name/logdump  /metadata  ext4  noatime,nosuid,nodev,discard,data=journal,commit=1  wait,check,formattable,first_stage_mount
```

First-stage init mounts `/metadata` before it maps super, whatever the fstab
order. No `avb=` flags: AVB is off on this device.

### device/xiaomi/msm8953-common

Needed for the switch:

| Commit | Subject | Why |
|---|---|---|
| `ba382bd` | BoardConfigCommon: drop the fixed system image size | a fixed 4 GiB `BOARD_SYSTEMIMAGE_PARTITION_SIZE` would put a 4 GiB image in super and fail the group check |
| `c60fd3a` | sepolicy: move the seinfo=default fallbacks to private seapp_contexts | with a real vendor.img the Treble check rejects vendor seapp entries without `name=` |
| `cf5e542` | sepolicy: let the kernel load firmware from /vendor/firmware | `/vendor/firmware` now carries `vendor_firmware_file` on its own partition (GPU `a530_pm4.fw`, camera `cpp_firmware`) |

On the same branch, but not caused by the switch (denial cleanup from the
first boots): `111d4a7`, `1fcda36`, `49efb98`, `b64a91c`, `b5f3d8d`,
`8a124f0`.

Already on `ack-6.18`, and needed so recovery and fastbootd are reachable:

| Commit | Subject |
|---|---|
| `f08307c` | BoardConfigCommon: let the kernel set force_normal_boot |
| `5f3495f` | init.recovery.qcom: default the USB controller to 7000000.usb |

SELinux needing no change: `by-name/super` was already `super_block_device`,
`logdump` already `metadata_block_device`. dm-user, snapuserd, gsid,
fastbootd, update_engine and snapshotctl are covered by platform policy.

### Build fallout

- **"Non-symlink system/product detected"**: leftovers from the folded layout.
  Run `m installclean` once when switching.
- Treble seapp check and the firmware_load denial: see the table above.

## 7. Kernel and recovery changes

Kernel 6.18-lts, commit `4956f9450eeb` "fs: proc: append
androidboot.force_normal_boot for skip_initramfs". Modern init expects
`androidboot.force_normal_boot=1` on a normal boot and otherwise starts
recovery from the same ramdisk. Putting it on the ROM's cmdline made recovery
unreachable. The patch (`fs/proc/cmdline.c`, Kconfig
`PROC_CMDLINE_APPEND_ANDROID_FORCE_NORMAL_BOOT`) appends it to `/proc/cmdline`
only when `skip_initramfs` is present. Normal boot starts Android, while
`adb reboot recovery` and `adb reboot fastboot` start recovery and fastbootd.

Recovery USB: recovery adb and fastbootd need a UDC name; on this kernel it's
`7000000.usb`, set as `sys.usb.controller` on init in `init.recovery.qcom.rc`.
Without it the screen stays black and adb never appears.

Recovery for the repartition step: OrangeFox R12.0 repacked with the same 6.18
kernel ([download](https://github.com/kurision/tissot-lineageos/releases/latest)), booted with `fastboot boot` (RAM only). Any recovery with a root shell
and `/dev/block/mmcblk0` works. A dynamic-partition-aware recovery (the ROM's
own) is only needed afterwards.

## 8. Flash sequence as performed

Wipes userdata. Back up personal data first.

1. Back up the current GPT and boot/misc, and compare the table with what the
   zip expects (only slot-attribute bits should differ):

   ```sh
   adb exec-out 'dd if=/dev/block/mmcblk0 bs=512 count=34'               > gpt_primary.bin
   adb exec-out 'dd if=/dev/block/mmcblk0 bs=512 skip=122142687 count=33' > gpt_backup.bin
   for p in boot_a boot_b misc; do adb exec-out "dd if=/dev/block/by-name/$p" > $p.img; done
   ```

   Keep full raw images of `persist`, `modemst1/2`, `fsg` and the bootloader
   chain from an earlier backup.

2. New boot image to both slots (bootloader), so the next recovery is the
   dynamic-partition-aware Lineage recovery:

   ```sh
   fastboot flash boot_a boot.img
   fastboot flash boot_b boot.img
   ```

3. Boot a recovery from RAM and run the zip from its root shell:

   ```sh
   fastboot boot OrangeFox-R12.0-tissot-6.18.img
   adb push Xiaomi_mi_a1_super_repartition.zip /tmp/super.zip
   adb shell 'cd /tmp && mkdir sz && cd sz && unzip ../super.zip && chmod 755 sgdisk &&
              sh META-INF/com/google/android/update-binary 3 1 /tmp/super.zip'
   ```

   It rewrote the table, verified it and rebooted into Lineage recovery. Re-dump
   the GPT and decode it independently.

4. fastbootd sees super:

   ```sh
   adb reboot fastboot
   fastboot getvar is-userspace           # yes
   fastboot getvar super-partition-name   # super
   fastboot getvar partition-size:super   # 0x183B00000 = 6504316928
   ```

5. Format `/metadata`, write super, pick the slot:

   ```sh
   fastboot format:ext4 logdump
   fastboot flash super super.img         # sparse, 10 chunks, ~107 s
   fastboot set_active a
   fastboot reboot recovery
   ```

6. Lineage recovery: Factory reset → Format data. If GApps are wanted, sideload
   them now, before the first boot.
7. Reboot system. boot_completed in ~70 s.

> Don't sideload the ROM zip onto a freshly repartitioned, blank super: in
> recovery `update_engine` reads the source slot's LP metadata, which doesn't
> exist yet. The first install must write LP metadata (`fastboot flash super
> super.img`, or `fastboot wipe-super super_empty.img` and then the
> partitions). Normal OTA zips work after that.

## 9. Verification

| Check | Command | Observed |
|---|---|---|
| GPT | re-dump + independent decode | CRCs valid, both arrays identical, only 25/26/49/50/51/52 changed |
| Dynamic partitions | `getprop ro.boot.dynamic_partitions` | true |
| Virtual A/B | `getprop ro.virtual_ab.enabled` / `.compression.enabled` | true / true |
| LP metadata | `lpdump` | `virtual_ab_device`, super 6504316928 B, system_a system_ext_a product_a vendor_a |
| Mounts | `mount` | `/`, `/system_ext`, `/product`, `/vendor` on dm-0..3; `/metadata` on p48; `/data` f2fs on p49 |
| Mapper | `ls /dev/block/mapper` | system_a system_ext_a product_a vendor_a + APEX devices |
| userdata | `df -h /data` | 51 GiB |
| Recovery / fastbootd | `adb reboot fastboot` | userspace fastboot, flashed super through it |
| Hardware | remoteproc, Wi-Fi, location | modem, ADSP, WCNSS running; Wi-Fi connected; GPS daemons up |

## 10. Rollback

Partitions other than the changed entries never move, so the old table is two
`dd` commands away. Run them from any recovery shell with the pre-change dump
(`gpt_primary.bin` and `gpt_backup.bin` from section 8) pushed to `/tmp`:

```sh
dd if=/tmp/gpt_primary.bin of=/dev/block/mmcblk0 bs=512 count=34
dd if=/tmp/gpt_backup.bin  of=/dev/block/mmcblk0 bs=512 seek=122142687
sync; reboot recovery
```

Then Format Data and flash a non-dynamic ROM to both slots; the old system and
vendor contents are gone. If IMEI or MACs are ever lost, restore `modemst1`,
`modemst2`, `fsg` and `persist` from your own partition backup.

## 11. Gotchas

- **sgdisk `0:0` start** means "start of the largest free block", not "first
  free sector". That's how the 4 GB zip left a 6 GiB hole. Give explicit
  sectors.
- **`--verify` exits 0** with problems found, and sgdisk can abort a write
  while exiting 0. Parse the output and re-read the headers.
- **Phantom GPT entries.** An unnamed 0–0 entry made sgdisk refuse every write.
  Delete it in the same call, guarded by an exact-match check.
- **Slot-dependent type GUIDs.** `boot`/`modem` type GUIDs and attributes swap
  between `_a`/`_b` on every slot change. Read them at write time.
- **Bootloader name lookups.** Old LK builds look up `system` by name. Keep
  stubs instead of deleting the entries.
- **force_normal_boot.** With recovery-as-boot on a `skip_initramfs`
  bootloader, a static cmdline flag makes recovery unreachable. Derive it from
  `skip_initramfs` in the kernel.
- **Blank super + sideload.** The first install must create LP metadata.
- **Fresh `/metadata`.** First-stage init won't format it; run
  `fastboot format:ext4` once, or VAB has nowhere to keep snapshot state.
- **No room for GApps.** Content-sized ext4 images have almost no free space.
  Reserve space in `product` and turn off shared dup blocks.
- **Old build leftovers.** `m installclean` when switching from folded system
  images to separate partitions.

## 12. Doing this on your device

For another Mi A1, use the generic tool (section 0). For a different device:

1. **Map the disk.** Dump and decode both GPT copies. List the entries that
   never move, anything the bootloader looks up by name, and what changes on a
   slot switch (switch once and diff).
2. **Find one contiguous region** for `super`: old system and vendor slots plus
   any holes. Align the start to 1 MiB. Size it for one slot of system +
   system_ext + product + vendor, plus GApps headroom, plus COW space (VABC with
   lz4 needs roughly 40–60% of the changed data).
3. **Write the zip** on this pattern: exact pre-checks, one sgdisk call, parsed
   verify, post-checks, printed rollback. Test it on image files carrying your
   real GPT, including negative cases, until it refuses everything but your
   exact table.
4. **Pick the VAB makefile for your boot layout:** `compression.mk` with a
   `vendor_boot`; `android_t_baseline.mk` plus manual first-stage packages with
   recovery-as-boot; the retrofit variants only if metadata stays on old
   partitions.
5. **Make recovery and fastbootd reachable first** (force_normal_boot handling,
   USB controller, fastboot HAL), and test `adb reboot fastboot` on the old
   layout.
6. **Build and inspect offline:** `lpdump super_empty.img`, the unsparsed
   `super.img` (`simg2img`, `lpunpack`), the first-stage ramdisk contents, and
   `virtual_ab*` in `misc_info.txt`.
7. **Flash:** back up; boot images to both slots; the zip from a RAM-booted
   recovery; then fastbootd: format `/metadata`, flash `super`, `set_active`;
   Format Data; boot. Keep SELinux permissive until the denials from the new
   partition labels are fixed.

## 13. Still open

- First over-the-air Virtual A/B update into slot B with no wipe, and its
  snapuserd merge (`snapshotctl dump`, `/metadata/ota`).
- SELinux enforcing once the remaining denials are confirmed gone.
- EROFS for the logical partitions (roughly a third smaller).
- AVB (`avb=` fstab flags, vbmeta) if ever enabled.
