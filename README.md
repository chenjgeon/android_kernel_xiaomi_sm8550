# Vermeer kernel CI recipe

A drop-in GitHub Actions setup for
[`chenjgeon/android_kernel_xiaomi_sm8550`](https://github.com/chenjgeon/android_kernel_xiaomi_sm8550)
(`lineage-24.0`, Linux 5.15.223, Poco F6 Pro / `vermeer`). It builds a
SUSFS-enabled GKI kernel with a selectable root manager (**KernelSU-Next** or
**SukiSU Nova**) and publishes a boot-only AnyKernel3 ZIP together with the
matching manager APK. Kernel source is **not** modified in your local tree;
everything is applied on a fresh CI checkout.

> [!IMPORTANT]
> **Tested ROM: xiaomi.eu only.** This kernel was flashed and verified on a
> Poco F6 Pro (`vermeer`) running **xiaomi.eu**. I have **not** tested it on
> stock MIUI/HyperOS, LineageOS, crDroid, PixelOS, or any other ROM, so I cannot
> confirm those are supported. GKI KMI, vendor modules, ramdisk layout and
> `vendor_boot` contents differ between ROM builds; flashing on an untested ROM
> can fail to boot or break hardware. Always keep a boot backup and test on a
> spare slot first.

## Verified on-device status

The release build `vermeer-10` was checked on xiaomi.eu with the following
results:

| Check | Result |
|---|---|
| Device | Poco F6 Pro / `vermeer` |
| ROM | xiaomi.eu, Android 13 GKI (`android13-5.15` KMI) |
| Kernel base | `5.15.223` from the `lineage-24.0` fork |
| Boot | Successful normal boot; boot reason `reboot,`, not watchdog/crash |
| SELinux | `Enforcing` |
| Root | `su` works; `id` returns `uid=0(root) context=u:r:ksu:s0` |
| SUSFS | `CONFIG_KSU_SUSFS=y`; `SUSFS_VERSION v2.4.0`; 131 `susfs_*` symbols in `System.map` |
| Kernel log | No `BUG:`, `Oops:`, `panic:`, module-version mismatch or failed module load |
| Known warning | One benign `dwc3_msm` USB warning: `Unbalanced enable for IRQ` |

> [!NOTE]
> `uname -r` is deliberately spoofed by SUSFS. To verify the real compiled
> kernel, use:
>
> ```sh
> adb shell su -c "dmesg | grep -m1 'Linux version'"
> ```

## What is included

Every group below is toggleable from the workflow dialog or with `FEATURE_*`
environment variables, except the base hardening and TMPFS layer, which are
always enabled because other features depend on them.

| Group | Implementation |
|---|---|
| KernelSU-Next | `pershoot/KernelSU-Next` `dev-susfs` @ `e726c598` — the SUSFS-capable fork used by WildKernels; selected with `root_flavor=kernelsu-next` (default) and linked into `drivers/kernelsu` |
| SukiSU Nova | `SukiSU-Nova/SukiSU-Nova` `builtin` @ `4bec532d` — the renamed SukiSU Ultra project with built-in SUSFS glue; selected with `root_flavor=sukisu-nova` |
| SUSFS4KSU | `simonpunk/susfs4ksu` @ `c1d1da42b74771944207ec45aaceff9c57e84985` on `gki-android13-5.15`, plus pershoot's two `fs/susfs.c` fixes and 5.15 `i_user_ns`/credential/fanotify compatibility helpers. Shared by both root flavors; builds `SUSFS_VERSION v2.4.0`. The standalone `xx_maps_sus_kernel.patch` is intentionally not applied. |
| NoMount | `maxsteeel/nomount` @ `c803cbf0`; `fs/nomount` symlink and `CONFIG_NOMOUNT=y` |
| Mountify | Userspace companion only; install the module on the device if you use it |
| Baseband Guard | `vc-teahouse/Baseband-guard` @ `48d9fde`; LSM enabled with `baseband_guard` in `CONFIG_LSM` |
| Networking | ipset, netfilter helpers/REJECT, WireGuard, FQ/FQ-CoDel/CAKE |
| BBR / BBRv3 | 5.15 backport with `CONFIG_TCP_CONG_BBR3=y`; default congestion control is `bbr` |
| TMPFS | `CONFIG_TMPFS_XATTR` and POSIX ACLs |
| BPF / eBPF / FUSE-BPF | `CONFIG_DEBUG_INFO_BTF`, BPF events, `CONFIG_FUSE_BPF` when declared, pahole 1.31 |
| NTSync | 5.15 compatibility patch, `ntsync_base.patch` and `CONFIG_NTSYNC=y` |
| Performance | 26 optional 5.15-adapted patches, **off by default** |
| DroidSpaces | kABI fix, `USER_NS` guard, ghost-task patch and namespace/overlay/xattr configs |
| Hardening | `gki_ptrace.patch` and `unicode_bypass_fix_6.1-.patch` for kernels < 5.16 / < 6.1 |

Defaults match the last verified build: root flavor `kernelsu-next`, all feature
groups **on**, performance patch stack **off**.

## Root manager flavors

The `root_flavor` dispatch input picks one root implementation; it is not an
additive checkbox.

| `root_flavor` | Kernel side | Bundled manager APK |
|---|---|---|
| `kernelsu-next` (default) | pershoot `dev-susfs` at `e726c598` | KernelSU-Next manager built at the upstream merge base `9af7088e` (CI run `45856606379`, UAPI 6) |
| `sukisu-nova` | `SukiSU-Nova/SukiSU-Nova` `builtin` at `4bec532d` | `SukiSU_Nova_v3.0.0_35000-arm64-v8a-release.apk` (package `com.sukisu.nova`) |
| `none` | no root integration | none |

The kernel-reported `KSU_VERSION` is aligned with the bundled KernelSU-Next
manager by pointing Kbuild's version base at the upstream merge base. GitHub
artifacts expire after about 90 days; if the pinned manager run is gone,
`ci/scripts/fetch-root-manager.sh` falls back to the latest KernelSU-Next `dev`
manager and warns. Check that fallback's UAPI before flashing, or bump
`KSU_MANAGER_RUN_ID` to a fresh run built from the same merge base.

SukiSU Nova and KernelSU-Next use different manager packages. Uninstall the
other manager before switching flavors, and install the APK from the release
after flashing the matching boot image.

> [!NOTE]
> Only the KernelSU-Next flavor has been flashed and verified on-device so far.
> The SukiSU Nova flavor uses the same SUSFS4KSU stack and passes the same
> config checks in CI, but it has not been boot-tested on hardware yet.

## Release assets

Every release contains only:

- `AnyKernel3-<tag>.zip` — the boot-only flashable package
- `features.json` — selected root flavor and feature groups
- `susfs-update.json` — SUSFS pin/update report
- the matching manager APK (omitted when `root_flavor=none`)

`Image.gz`, `System.map`, `defconfig` and DTB tarballs are intentionally **not**
published.

## Flash safety

- The AnyKernel3 ZIP flashes **boot only**. Do **not** flash `vendor_boot`,
  `vbmeta`, `dtbo`, `super`, `modem` or firmware from this package.
- No wipe is required or recommended.
- Back up your current boot image before flashing.
- The safest test is to flash the **inactive slot** first, then switch to it.
  If you intentionally replace your current slot, make sure the other slot
  still holds a known-good kernel.
- If a build bootloops, switch back to the backup slot:

  ```sh
  fastboot set_active <backup-slot>
  fastboot reboot
  ```

## Install into your kernel fork

Copy the contents of this directory into the root of your kernel fork:

- `.github/workflows/build-kernel.yml` → `.github/workflows/build-kernel.yml`
- `.github/workflows/check-susfs-updates.yml` → `.github/workflows/check-susfs-updates.yml`
- `ci/` → `ci/` (scripts, patches, config fragments and AnyKernel3 template)

Then commit and push:

```bash
git add .github/workflows ci README.md
git commit -m "CI: build vermeer kernel with selectable features"
git push origin lineage-24.0
```

Trigger the build from the Actions tab with **Run workflow**, or push a `v*`
tag to build the default profile.

## What the workflow does

1. Checks out the fork, resolves the selected root flavor/feature profile and
   reports whether a newer SUSFS commit exists.
2. Installs build dependencies and GNU AArch64/ARM32 binutils.
3. Downloads AOSP Clang **r450784e** and builds pahole 1.31 only when BPF/BTF
   is enabled.
4. Applies only the vendored patches whose feature group is enabled, then
   integrates the selected root manager (KernelSU-Next or SukiSU Nova) and
   SUSFS at their pinned commits.
5. Creates `.config` from `gki_defconfig`,
   `arch/arm64/configs/vendor/vermeer_GKI.config` and the enabled
   `ci/config/*.fragment` files.
6. Builds `Image.gz`, modules and DTBs with Clang 14.
7. Downloads the manager APK that matches the selected root flavor.
8. Packages a boot-only AnyKernel3 ZIP plus `features.json`,
   `susfs-update.json` and the manager APK into a GitHub Release.

## Feature checkboxes

The `build-kernel.yml` run dialog exposes these toggles:

| Dispatch input | Controls |
|---|---|
| `root_flavor` | Root manager: `kernelsu-next`, `sukisu-nova`, or `none` (no root/SUSFS); also selects the bundled APK |
| `enable_nomount` | `fs/nomount` symlink, Kconfig source and `CONFIG_NOMOUNT=y` |
| `enable_baseband_guard` | BBG clone, LSM hookup, `CONFIG_LSM` and `CONFIG_BBG=y` |
| `enable_bbr` | BBRv3 backport patch and `bbr.fragment` |
| `enable_bpf_btf` | `bpf.fragment`, FUSE-BPF fragment, pahole build and `CONFIG_DEBUG_INFO_BTF` check |
| `enable_ntsync` | NTSync compatibility/base patches and `CONFIG_NTSYNC=y` |
| `enable_cifs` | `cifs.fragment` and `CONFIG_CIFS=y` |
| `enable_droidspaces` | DroidSpaces patches and `droidspaces.fragment` |
| `enable_networking` | `networking.fragment` — WireGuard, ipset, FQ/FQ-CoDel/CAKE |
| `apply_performance` | The 26 optional performance patches; **off** by default |

The selected profile is printed in the job summary and saved as `features.json`
in the release assets. The same switches work locally:

```bash
ROOT_FLAVOR=kernelsu-next \
FEATURE_NOMOUNT=no \
FEATURE_BBG=yes \
FEATURE_BBR=yes \
FEATURE_BPF_BTF=no \
FEATURE_NTSYNC=no \
FEATURE_CIFS=no \
FEATURE_DROIDSPACES=no \
FEATURE_NETWORKING=yes \
FEATURE_PERFORMANCE=no \
bash ci/scripts/apply-patches.sh \
  --kernel /path/to/kernel \
  --additions ci \
  --workspace /path/to/work
```

`ci/scripts/feature-flags.sh` accepts `yes/no`, `true/false`, `1/0` and
`on/off`. Unknown values are treated as `no`. `ROOT_FLAVOR` also accepts the
aliases `next`, `sukisu`, `nova` and `ultra`; when it is unset, the legacy
`FEATURE_KSU_SUSFS=yes|no` switch selects `kernelsu-next` or `none`.

> [!WARNING]
> With `root_flavor=none` the resulting ZIP has **no root and no SUSFS
> hiding**. Only do this if you intentionally want a plain kernel.

## SUSFS update checker

`ci/scripts/check-susfs-update.sh` compares the SUSFS pin in
`ci/scripts/apply-patches.sh` against the GitLab API for the configured branch
(`gki-android13-5.15`) and reports:

- pinned commit and latest commit
- SUSFS version from `kernel_patches/include/linux/susfs.h`
- commit title, date and URL
- `update_available=true|false`

Usage:

```bash
bash ci/scripts/check-susfs-update.sh \
  --pin-file ci/scripts/apply-patches.sh \
  --doc-file README.md \
  --json susfs-update.json
```

Add `--update` to rewrite the pin and matching SHA in `--doc-file` when a newer
commit exists. Add `--fail-on-update` to exit with status `2` for gating.

Two workflows use it:

- `.github/workflows/build-kernel.yml` runs it on every build and uploads
  `susfs-update.json`. A newer commit produces a warning annotation but does
  not fail the build.
- `.github/workflows/check-susfs-updates.yml` runs daily. When an update is
  available it opens or refreshes an issue and a pin-bump pull request. Manual
  dispatch can also build with the latest SUSFS commit without merging the PR.

`build-kernel.yml` accepts a `susfs_commit` input so you can test any SUSFS
commit immediately without editing the repository pin.

## Updating pins

Edit the defaults at the top of `ci/scripts/apply-patches.sh`, or override them
with repository variables, environment variables or workflow inputs:

```text
KSU_COMMIT
KSU_UPSTREAM_BASE
NOVA_COMMIT
SUSFS_COMMIT
NOMOUNT_COMMIT
BBG_COMMIT
```

`KSU_UPSTREAM_BASE` and `KSU_MANAGER_RUN_ID` / `KSU_MANAGER_APK_SHA256` in
`ci/scripts/fetch-root-manager.sh` are coupled: the manager APK must be built at
the upstream merge base the kernel reports its version from. Bump them together
when `KSU_COMMIT` moves; the fetch script falls back to the latest `dev` manager
if the pinned artifact has expired, so confirm that fallback's UAPI matches.

Feature selection is independent: use the `FEATURE_*` variables or the dispatch
checkboxes described above.

## Caveats and troubleshooting

- The patch recipes come from `WildKernels/kernel_patches` and
  `GKI_KernelSU_SUSFS`. Upstream's 5.15 matrix stops before sublevel **223**,
  so context drift is possible. Required patches are applied with `--fuzz=3`
  and fail the job on rejects; fix the affected patch or adjust its manifest
  row if that happens.
- `CONFIG_LSM` changes and GKI KMI symbol changes can break vendor module
  loading on some ROMs. This is the main reason other ROMs remain untested.
- If modules fail to load, check the log for version mismatch messages before
  blaming the kernel:

  ```sh
  adb shell su -c "dmesg | grep -iE 'disagrees about version|failed to load module|modprobe: failed'"
  ```

- A lack of root usually means the manager app is missing/not authorized or the
  ZIP was built with `root_flavor=none`. It does not mean `adb shell` is rooted;
  plain `adb shell id` normally stays `uid=2000(shell)`. Install the APK from the
  same release as the boot image.
- The manager APK and kernel must report the same UAPI version. KernelSU-Next
  and SukiSU Nova use different packages (`me.weishu.kernelsu` vs
  `com.sukisu.nova`); uninstall the other manager when switching flavors.
- No local kernel build was performed while preparing these files (Windows
  host, no Linux build environment). Validate each CI run carefully.
- If you successfully test another ROM, please report the ROM build date,
  active slot, real `Linux version` from `dmesg`, and whether root/SUSFS and
  hardware work.
