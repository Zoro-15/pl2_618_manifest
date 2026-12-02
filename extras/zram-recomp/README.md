# zram recompression (extra, not in the ROM)

Pieces of a `tissot-zram-recomp` module (Magisk/KernelSU style), written on
another machine during the bring-up. Pages that sit untouched in zram for
10 minutes get recompressed with zstd. Hot pages stay on the fast primary
algorithm.

**Status:** not part of the device trees or any build in this repo. It was
carried over as-is and hasn't been verified on the current ROM. The ROM
itself sizes zram through `mmd` (`mmd.zram.size=50%`, see `LOG.md`).

| File | Goes to | What it does |
|---|---|---|
| `init.tissot.zram.rc` | `/vendor/etc/init/` | at `post-fs-data`, registers `zstd` as zram0's recompression algorithm (before `swapon_all` sizes zram0); starts the service at `sys.boot_completed=1` |
| `zram-recomp.sh` | `/vendor/bin/` | marks all pages idle, then every 600 s recompresses the idle ones (`type=idle`) and re-marks. No `threshold=`, because this zram rejects any result not below it |
| `fstab.zram` | `/vendor/etc/` | a 4 GiB zram0, 4 streams, swap priority 10 |
| `zram_recomp.te` | vendor sepolicy | domain for the script: run the vendor shell and toolbox, read and write `sysfs_zram` |
| `file_contexts.zram_recomp` | vendor `file_contexts` | labels the script `zram_recomp_exec` |

`recomp_algorithm` and `recompress` need `CONFIG_ZRAM_MULTI_COMP`, which the
6.18 port kernel has. On the phone (2026-12-02), zram0 used lz4 with zstd
already registered as recompression algorithm #1, so something installed
there (probably this module) is active. The script exits quietly if zstd
isn't registered.

To carry this into the ROM, add the script and rc to `PRODUCT_COPY_FILES`
or a `sh_binary`/`prebuilt_etc` in `device/xiaomi/msm8953-common`. Put the
policy into `sepolicy/vendor`, and check `mmd`'s zram sizing doesn't fight
`fstab.zram`.
