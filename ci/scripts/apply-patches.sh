#!/usr/bin/env bash
# Apply the vermeer feature stack to a clean LineageOS android_kernel_xiaomi_sm8550 tree.
#
# Usage:
#   bash apply-patches.sh --kernel /path/to/kernel --additions /path/to/additions --workspace /path/to/workspace
#
# The script is idempotent for the integration steps (symlinks / Makefile lines)
# but patch application itself expects a fresh checkout.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=feature-flags.sh
. "$SCRIPT_DIR/feature-flags.sh"

KERNEL_ROOT=""
ADDITIONS=""
WORKSPACE=""

# Upstream pins used by the proven 5.15 recipes.
# WildKernels builds SUSFS-enabled "next" kernels from pershoot's dev-susfs
# fork: upstream KernelSU-Next has no CONFIG_KSU_SUSFS Kconfig, so every
# CONFIG_KSU_SUSFS* entry is silently dropped by olddefconfig and the kernel
# ends up with zero susfs symbols. The fork carries the Kconfig declarations
# and the kernel-side SUSFS glue.
KSU_REPO="https://github.com/pershoot/KernelSU-Next.git"
KSU_BRANCH="dev-susfs"
# This pin exposes KERNEL_SU_UAPI_VERSION = 7; the bundled manager must be
# built from KSU_UPSTREAM_BASE (same UAPI) or root will refuse to start.
KSU_COMMIT="${KSU_COMMIT:-63da0cb80ed5da28cdaa6c6c13dd0f79c832c2a3}"
# Merge base of KSU_COMMIT with upstream KernelSU-Next `dev`. The release
# manager APK is built at this commit, so pointing Kbuild's version base here
# keeps the kernel-reported KSU_VERSION aligned with the bundled manager.
# Bump together with KSU_COMMIT and KSU_MANAGER_RUN_ID in fetch-root-manager.sh.
KSU_UPSTREAM_BASE="${KSU_UPSTREAM_BASE:-5f62366c8d74fafea80c6911068fdc37b1cc7312}"
# SukiSU Nova (the renamed SukiSU Ultra project) ships the SUSFS-aware kernel
# glue on its `builtin` branch. `main` is kprobe-based and has no
# CONFIG_KSU_SUSFS Kconfig, so it cannot be used for a SUSFS build.
NOVA_REPO="https://github.com/SukiSU-Nova/SukiSU-Nova.git"
NOVA_BRANCH="builtin"
NOVA_COMMIT="${NOVA_COMMIT:-4bec532dd447e2852aa8932afa768255350c103a}"
SUSFS_REPO="https://gitlab.com/simonpunk/susfs4ksu.git"
SUSFS_BRANCH="gki-android13-5.15"
SUSFS_COMMIT="${SUSFS_COMMIT:-c5bef918803b70f1852cdd954665cddc1d8d7c6e}"
NOMOUNT_REPO="https://github.com/maxsteeel/nomount.git"
NOMOUNT_COMMIT="${NOMOUNT_COMMIT:-ad478afd5f2382742e1fa1a5deef206e0fa1367d}"
BBG_REPO="https://github.com/vc-teahouse/Baseband-guard.git"
BBG_COMMIT="${BBG_COMMIT:-48d9fdea643bcb41d204541400e9d8656b97a54f}"

log()  { printf '\033[1;32m[*]\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m[!]\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[1;31m[ERROR]\033[0m %s\n' "$*" >&2; exit 1; }

retry() {
  local n=0
  until "$@"; do
    n=$((n + 1))
    [ "$n" -ge 5 ] && return 1
    warn "retry $n/5: $*"
    sleep 5
  done
}

# Idempotently add a `source "..."` line before the last endmenu of a Kconfig.
source_before_last_endmenu() {
  local file="$1" line="$2"
  grep -Fq "$line" "$file" && return 0
  if grep -q '^endmenu[[:space:]]*$' "$file"; then
    awk -v src="$line" '{a[NR]=$0} END{last=0; for(i=1;i<=NR;i++) if(a[i] ~ /^endmenu[[:space:]]*$/) last=i;
         for(i=1;i<=NR;i++){ if(i==last) print src; print a[i] }}' \
      "$file" > "$file.tmp"
    mv "$file.tmp" "$file"
  else
    printf '\n%s\n' "$line" >> "$file"
  fi
  grep -Fq "$line" "$file" || die "could not add '$line' to $file"
}

while [ $# -gt 0 ]; do
  case "$1" in
    --kernel)    KERNEL_ROOT="$2"; shift 2 ;;
    --additions) ADDITIONS="$2"; shift 2 ;;
    --workspace) WORKSPACE="$2"; shift 2 ;;
    --no-performance) APPLY_PERFORMANCE=no; shift ;;
    *) die "unknown argument: $1" ;;
  esac
done

[ -n "$KERNEL_ROOT" ] || KERNEL_ROOT="$(pwd)"
[ -n "$ADDITIONS" ]   || ADDITIONS="$(cd "$(dirname "$0")/.." && pwd)"
[ -n "$WORKSPACE" ]   || WORKSPACE="$(dirname "$KERNEL_ROOT")"

KERNEL_ROOT="$(cd "$KERNEL_ROOT" && pwd)"
ADDITIONS="$(cd "$ADDITIONS" && pwd)"
mkdir -p "$WORKSPACE"

[ -f "$KERNEL_ROOT/Makefile" ] || die "no kernel Makefile at $KERNEL_ROOT"

log "selected features:"
feature_summary | while IFS= read -r line; do log "  $line"; done

# Detect and record the kernel sublevel (the patch set is 5.15-specific).
MAJ=$(awk '/^VERSION =/ {print $3; exit}' "$KERNEL_ROOT/Makefile")
MIN=$(awk '/^PATCHLEVEL =/ {print $3; exit}' "$KERNEL_ROOT/Makefile")
SUB=$(awk '/^SUBLEVEL =/ {print $3; exit}' "$KERNEL_ROOT/Makefile")
log "kernel ${MAJ}.${MIN}.${SUB}"
[ "${MAJ}.${MIN}" = "5.15" ] || die "this patch set targets 5.15, got ${MAJ}.${MIN}"
[ "$SUB" -ge 150 ] || warn "sublevel $SUB is older than the recipes were tested against"

# This fork ships stray *.rej files (e.g. under drivers/input/touchscreen/).
# Snapshot them so reject checks only see files created by this run.
BASELINE_REJECTS="$WORKSPACE/baseline-rejects.txt"
CURRENT_REJECTS="$WORKSPACE/current-rejects.txt"
find "$KERNEL_ROOT" -name '*.rej' -type f -print 2>/dev/null | LC_ALL=C sort > "$BASELINE_REJECTS"

new_rejects() {
  find "$KERNEL_ROOT" -name '*.rej' -type f -print 2>/dev/null | LC_ALL=C sort > "$CURRENT_REJECTS"
  LC_ALL=C comm -13 "$BASELINE_REJECTS" "$CURRENT_REJECTS"
}

# ---------------------------------------------------------------------------
# Helper: apply one patch, fail loudly on rejects (or warn for optional ones).
# ---------------------------------------------------------------------------
apply_patch() {
  local label="$1" file="$2" strip="$3" fuzz="$4" required="$5"
  local input="$file"
  [ -f "$file" ] || die "missing patch: $file"

  # Two performance patches need the 5.11-5.15 symbol form used upstream.
  case "$label" in
    perf-memcmp)
      input="$WORKSPACE/${label}.patch"
      sed -e 's/SYM_FUNC_START(__pi_memcmp)/SYM_FUNC_START_WEAK_PI(memcmp)/' \
          -e 's/SYM_FUNC_END(__pi_memcmp)/SYM_FUNC_END_PI(memcmp)/' \
          -e 's/SYM_FUNC_ALIAS_WEAK(memcmp, __pi_memcmp)/EXPORT_SYMBOL_NOKASAN(memcmp)/' \
          "$file" > "$input"
      ;;
    perf-clear-page)
      input="$WORKSPACE/${label}.patch"
      sed -e 's/SYM_FUNC_START_PI(clear_page)/SYM_FUNC_START_PI(__pi_clear_page)/' \
          "$file" > "$input"
      ;;
  esac

  log "patch: $label ($(basename "$input"))"
  if ! patch -d "$KERNEL_ROOT" -p"$strip" --forward --fuzz="$fuzz" -i "$input"; then
    if [ "$required" = yes ]; then
      die "required patch failed: $label"
    fi
    warn "optional patch failed, skipping: $label"
  fi

  local rejects
  rejects="$(new_rejects)"
  if [ -n "$rejects" ]; then
    printf '%s\n' "$rejects" >&2
    while IFS= read -r rej; do
      rm -f "$rej" "${rej%.rej}.orig"
    done <<< "$rejects"
    if [ "$required" = yes ]; then
      die "required patch left rejects: $label"
    fi
    warn "optional patch left rejects, skipping: $label"
  fi
}

# ---------------------------------------------------------------------------
# 1. Vendored 5.15 patches (manifest).
# ---------------------------------------------------------------------------
MANIFEST="$ADDITIONS/patches/manifest.tsv"
[ -f "$MANIFEST" ] || die "missing $MANIFEST"

while IFS=$'\t' read -r name rel strip fuzz required note group; do
  case "${name:-}" in ''|\#*) continue ;; esac
  [ -z "${rel:-}" ] && continue
  group="${group:-core}"

  enabled="yes"
  case "$group" in
    bbr)         enabled="$FEATURE_BBR" ;;
    ntsync)      enabled="$FEATURE_NTSYNC" ;;
    droidspaces) enabled="$FEATURE_DROIDSPACES" ;;
    performance) enabled="$FEATURE_PERFORMANCE" ;;
  esac
  if [ "$enabled" != yes ]; then
    warn "skipping patch $name (feature group '$group' disabled)"
    continue
  fi
  if [ "${required:-}" = no ] && [ "$FEATURE_PERFORMANCE" != yes ]; then
    warn "skipping optional patch $name (performance patches disabled)"
    continue
  fi
  apply_patch "$name" "$ADDITIONS/patches/$rel" "${strip:-1}" "${fuzz:-3}" "${required:-yes}"
done < "$MANIFEST"

# ---------------------------------------------------------------------------
# 2. Root manager (KernelSU-Next or SukiSU Nova).
# ---------------------------------------------------------------------------
clone_pinned() {
  local repo="$1" commit="$2" dir="$3" branch_hint="${4:-}"
  if [ -d "$dir/.git" ]; then
    log "reusing $(basename "$dir") checkout"
  else
    rm -rf "$dir"
    log "cloning $repo -> $dir"
    retry git clone --no-checkout "$repo" "$dir"
  fi
  # Always checkout: a --no-checkout clone has an empty worktree even when
  # HEAD already happens to equal the requested commit.
  retry git -C "$dir" fetch --depth=1 origin "$commit" || \
    retry git -C "$dir" fetch --depth=1 origin "$branch_hint"
  git -C "$dir" checkout --detach "$commit"
  [ "$(git -C "$dir" rev-parse HEAD)" = "$commit" ] || die "pin mismatch in $dir"
}

if [ "$FEATURE_KSU_SUSFS" = yes ]; then
  case "$ROOT_FLAVOR" in
    sukisu-nova)
      KSU_LABEL="SukiSU Nova"
      KSU_DIR="$WORKSPACE/SukiSU-Nova"
      clone_pinned "$NOVA_REPO" "$NOVA_COMMIT" "$KSU_DIR" "$NOVA_BRANCH"
      # Nova's kernel/Makefile unshallows during make to derive its version.
      # Do it once here so a network failure stops the run instead of racing
      # the kernel build; the GitHub API path still works if this is skipped.
      if [ -f "$KSU_DIR/.git/shallow" ]; then
        retry git -C "$KSU_DIR" fetch --unshallow --tags origin || \
          warn "could not unshallow SukiSU Nova; version string may use the GitHub API"
      fi
      ;;
    *)
      KSU_LABEL="KernelSU-Next"
      KSU_DIR="$WORKSPACE/KernelSU-Next"
      clone_pinned "$KSU_REPO" "$KSU_COMMIT" "$KSU_DIR" "$KSU_BRANCH"
      # Kbuild derives KSU_VERSION from merge-base(HEAD, origin/HEAD). On a
      # detached shallow checkout both are wrong (count=1 -> version 30001).
      # Unshallow the pin and park origin/HEAD on the upstream merge base so
      # the kernel reports the same version as the bundled manager APK.
      if [ -f "$KSU_DIR/.git/shallow" ]; then
        retry git -C "$KSU_DIR" fetch --unshallow origin "$KSU_COMMIT" || \
          warn "could not unshallow KernelSU-Next; KSU_VERSION will use the shallow fallback"
      fi
      if ! [ -f "$KSU_DIR/.git/shallow" ] && \
         git -C "$KSU_DIR" cat-file -e "${KSU_UPSTREAM_BASE}^{commit}" 2>/dev/null; then
        git -C "$KSU_DIR" update-ref refs/remotes/origin/main "$KSU_UPSTREAM_BASE"
        git -C "$KSU_DIR" symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/main
        log "KernelSU-Next version base: $KSU_UPSTREAM_BASE (matches bundled manager)"
      else
        warn "KernelSU-Next base $KSU_UPSTREAM_BASE unavailable; version may not match the bundled manager"
      fi
      ;;
  esac
  log "root manager: $KSU_LABEL ($ROOT_FLAVOR)"

  [ -f "$KSU_DIR/kernel/Kconfig" ] && [ -f "$KSU_DIR/kernel/Makefile" ] || \
    die "$KSU_LABEL checkout has no kernel/ integration"
  grep -q '^config KSU_SUSFS$' "$KSU_DIR/kernel/Kconfig" || \
    die "$KSU_LABEL checkout has no KSU_SUSFS Kconfig - CONFIG_KSU_SUSFS* would be dropped"
  ln -sfn "$(realpath --relative-to="$KERNEL_ROOT/drivers" "$KSU_DIR/kernel")" "$KERNEL_ROOT/drivers/kernelsu"
  grep -q 'obj-$(CONFIG_KSU) += kernelsu/' "$KERNEL_ROOT/drivers/Makefile" || \
    printf '\nobj-$(CONFIG_KSU) += kernelsu/\n' >> "$KERNEL_ROOT/drivers/Makefile"
  source_before_last_endmenu "$KERNEL_ROOT/drivers/Kconfig" 'source "drivers/kernelsu/Kconfig"'

  if [ "$ROOT_FLAVOR" = kernelsu-next ]; then
    # build.sh's mrproper phase has no .config; demote the guard to a warning.
    if grep -q 'KernelSU requires either CONFIG_KPROBES' "$KSU_DIR/kernel/Kbuild"; then
      sed -i 's/$(error "KernelSU requires either CONFIG_KPROBES=y or CONFIG_KSU_SUSFS=y")/$(warning "KernelSU requires either CONFIG_KPROBES=y or CONFIG_KSU_SUSFS=y")/' \
        "$KSU_DIR/kernel/Kbuild"
    fi
  fi

# ---------------------------------------------------------------------------
# 3. SUSFS4KSU (kernel side) + 5.15 compatibility helpers.
# ---------------------------------------------------------------------------
SUSFS_DIR="$WORKSPACE/susfs4ksu"
clone_pinned "$SUSFS_REPO" "$SUSFS_COMMIT" "$SUSFS_DIR" "$SUSFS_BRANCH"

# The SUSFS-capable root flavors cherry-pick two pershoot fs/susfs.c fixes onto
# the susfs4ksu checkout before copying the sources into the kernel:
#   6387756 fs/susfs: Allow core to be built with no features
#   161c058 fs/susfs: Implement SuSFS and Toolkit coexistence
for fix in 6387756d64b3ab9ececefc4523627a9ee05a7519 \
           161c058fed5544a6573d87124f346dadd5c4962d; do
  if ! git -C "$SUSFS_DIR" cat-file -e "${fix}^{commit}" 2>/dev/null; then
    retry git -C "$SUSFS_DIR" fetch https://gitlab.com/pershoot/susfs4ksu.git "$fix"
  fi
  log "cherry-picking pershoot SUSFS fix $fix"
  git -C "$SUSFS_DIR" cherry-pick --no-edit "$fix" || \
    die "failed to cherry-pick pershoot SUSFS fix $fix"
done

cp -a "$SUSFS_DIR/kernel_patches/fs/." "$KERNEL_ROOT/fs/"
cp -a "$SUSFS_DIR/kernel_patches/include/linux/." "$KERNEL_ROOT/include/linux/"
SUSFS_PATCH="$SUSFS_DIR/kernel_patches/50_add_susfs_in_gki-android13-5.15.patch"
[ -f "$SUSFS_PATCH" ] || die "missing SUSFS patch $SUSFS_PATCH"
cp "$SUSFS_PATCH" "$WORKSPACE/susfs-base.patch"
# Newer 5.15.227 stable kernels check vfs_getattr()'s return value in
# vfs_statx(); SUSFS's 5.15 patch expects stat->mnt_id right after it.
python3 "$ADDITIONS/scripts/compat/susfs_stat_compat.py" \
  "$KERNEL_ROOT" "$WORKSPACE/susfs-base.patch"
apply_patch "susfs-base" "$WORKSPACE/susfs-base.patch" 1 3 yes

for helper in susfs_idmap_compat.py susfs_guard_priority_helpers.py; do
  [ -f "$ADDITIONS/scripts/compat/$helper" ] || die "missing compat helper $helper"
  python3 "$ADDITIONS/scripts/compat/$helper" "$KERNEL_ROOT/fs/susfs.c"
done
# With CONFIG_KSU_SUSFS* actually enabled, the SUSFS patch widens show_fdinfo()
# but leaves fanotify_fdinfo() at two arguments -> -Werror when FANOTIFY=y.
[ -f "$ADDITIONS/scripts/compat/susfs_fdinfo_fanotify_arity.py" ] || \
  die "missing compat helper susfs_fdinfo_fanotify_arity.py"
python3 "$ADDITIONS/scripts/compat/susfs_fdinfo_fanotify_arity.py" "$KERNEL_ROOT"
else
  warn "skipping root manager + SUSFS integration (root flavor: $ROOT_FLAVOR)"
fi

if [ "$FEATURE_NOMOUNT" = yes ]; then
# ---------------------------------------------------------------------------
# 4. NoMount.
# ---------------------------------------------------------------------------
NOMOUNT_DIR="$WORKSPACE/NoMount"
clone_pinned "$NOMOUNT_REPO" "$NOMOUNT_COMMIT" "$NOMOUNT_DIR" dev
[ -d "$NOMOUNT_DIR/kernel/src" ] || die "NoMount checkout has no kernel/src"
ln -sfn "$(realpath --relative-to="$KERNEL_ROOT/fs" "$NOMOUNT_DIR/kernel/src")" "$KERNEL_ROOT/fs/nomount"
grep -q 'obj-$(CONFIG_NOMOUNT) += nomount/' "$KERNEL_ROOT/fs/Makefile" || \
  printf '\nobj-$(CONFIG_NOMOUNT) += nomount/\n' >> "$KERNEL_ROOT/fs/Makefile"
source_before_last_endmenu "$KERNEL_ROOT/fs/Kconfig" 'source "fs/nomount/Kconfig"'
else
  warn "skipping NoMount integration (FEATURE_NOMOUNT=$FEATURE_NOMOUNT)"
fi

if [ "$FEATURE_BBG" = yes ]; then
# ---------------------------------------------------------------------------
# 5. Baseband Guard (BBG) LSM.
# ---------------------------------------------------------------------------
BBG_DIR="$WORKSPACE/Baseband-guard"
clone_pinned "$BBG_REPO" "$BBG_COMMIT" "$BBG_DIR" main
ln -sfn "$(realpath --relative-to="$KERNEL_ROOT/security" "$BBG_DIR")" "$KERNEL_ROOT/security/baseband-guard"
grep -q 'obj-$(CONFIG_BBG) += baseband-guard/' "$KERNEL_ROOT/security/Makefile" || \
  printf '\nobj-$(CONFIG_BBG) += baseband-guard/\n' >> "$KERNEL_ROOT/security/Makefile"
source_before_last_endmenu "$KERNEL_ROOT/security/Kconfig" 'source "security/baseband-guard/Kconfig"'
# Add baseband_guard to the built-in LSM list if the default is still stock.
if grep -q '^config LSM$' "$KERNEL_ROOT/security/Kconfig" && \
   ! grep -q 'default "landlock,yama,selinux,baseband_guard' "$KERNEL_ROOT/security/Kconfig"; then
  sed -i '/^config LSM$/,/^help$/{ /^[[:space:]]*default/ { /baseband_guard/! s/selinux/selinux,baseband_guard/ } }' \
    "$KERNEL_ROOT/security/Kconfig"
fi
else
  warn "skipping Baseband Guard integration (FEATURE_BBG=$FEATURE_BBG)"
fi

# ---------------------------------------------------------------------------
# 6. Optional config additions and final reject scan.
# ---------------------------------------------------------------------------
: > "$WORKSPACE/fuse-bpf.fragment"
if [ "$FEATURE_BPF_BTF" != yes ]; then
  warn "skipping FUSE-BPF fragment (FEATURE_BPF_BTF=$FEATURE_BPF_BTF)"
elif grep -qs '^config FUSE_BPF' "$KERNEL_ROOT/fs/fuse/Kconfig"; then
  echo 'CONFIG_FUSE_BPF=y' > "$WORKSPACE/fuse-bpf.fragment"
  log "CONFIG_FUSE_BPF is declared; enabling it"
else
  warn "CONFIG_FUSE_BPF is not declared in this tree; skipping"
fi

REJECTS="$(new_rejects)"
[ -z "$REJECTS" ] || { printf '%s\n' "$REJECTS" >&2; die "patch rejects remain in the kernel tree"; }

log "feature stack applied to $KERNEL_ROOT"
