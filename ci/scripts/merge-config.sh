#!/usr/bin/env bash
# Build .config: gki_defconfig + vermeer vendor fragment + feature fragments.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=feature-flags.sh
. "$SCRIPT_DIR/feature-flags.sh"

KERNEL_ROOT=""
OUT_DIR=""
ADDITIONS=""
WORKSPACE=""

while [ $# -gt 0 ]; do
  case "$1" in
    --kernel) KERNEL_ROOT="$2"; shift 2 ;;
    --out) OUT_DIR="$2"; shift 2 ;;
    --additions) ADDITIONS="$2"; shift 2 ;;
    --workspace) WORKSPACE="$2"; shift 2 ;;
    *) printf 'unknown argument: %s\n' "$1" >&2; exit 1 ;;
  esac
done

KERNEL_ROOT="$(cd "$KERNEL_ROOT" && pwd)"
ADDITIONS="$(cd "$ADDITIONS" && pwd)"
[ -n "$WORKSPACE" ] || WORKSPACE="$(dirname "$KERNEL_ROOT")"
[ -n "$OUT_DIR" ] || OUT_DIR="$WORKSPACE/out"
mkdir -p "$OUT_DIR"

# kconfig's host tools are built with ld.lld when LLVM=1, so the Clang binutils
# must be on PATH for gki_defconfig/olddefconfig as well as for the kernel build.
if [ -n "${CLANG_BIN:-}" ]; then
  export PATH="$CLANG_BIN:${BINUTILS_BIN:-/usr/bin}:$PATH"
fi

VENDOR_CONFIG="$KERNEL_ROOT/arch/arm64/configs/vendor/vermeer_GKI.config"
[ -f "$VENDOR_CONFIG" ] || { echo "missing $VENDOR_CONFIG" >&2; exit 1; }

echo "[*] selected features:"
feature_summary | while IFS= read -r line; do echo "    $line"; done

MAKE_ARGS=( -C "$KERNEL_ROOT" O="$OUT_DIR" ARCH=arm64 LLVM=1 CC=clang )

echo "[*] generating gki_defconfig"
make "${MAKE_ARGS[@]}" gki_defconfig

FRAGMENTS=(
  "$VENDOR_CONFIG"
  "$ADDITIONS/config/features.fragment"
)
if [ "$FEATURE_KSU_SUSFS" = yes ]; then   FRAGMENTS+=( "$ADDITIONS/config/root.fragment" );        fi
if [ "$FEATURE_BBG" = yes ]; then         FRAGMENTS+=( "$ADDITIONS/config/bbg.fragment" );         fi
if [ "$FEATURE_BBR" = yes ]; then         FRAGMENTS+=( "$ADDITIONS/config/bbr.fragment" );         fi
if [ "$FEATURE_BPF_BTF" = yes ]; then     FRAGMENTS+=( "$ADDITIONS/config/bpf.fragment" );         fi
if [ "$FEATURE_NOMOUNT" = yes ]; then     FRAGMENTS+=( "$ADDITIONS/config/nomount.fragment" );     fi
if [ "$FEATURE_NTSYNC" = yes ]; then      FRAGMENTS+=( "$ADDITIONS/config/ntsync.fragment" );      fi
if [ "$FEATURE_NETWORKING" = yes ]; then  FRAGMENTS+=( "$ADDITIONS/config/networking.fragment" );  fi
if [ "$FEATURE_CIFS" = yes ]; then        FRAGMENTS+=( "$ADDITIONS/config/cifs.fragment" );        fi
if [ "$FEATURE_DROIDSPACES" = yes ]; then FRAGMENTS+=( "$ADDITIONS/config/droidspaces.fragment" ); fi
if [ "$FEATURE_KCONFIG_EXTRAS" = yes ]; then
  FRAGMENTS+=( "$ADDITIONS/config/kconfig-extras.fragment" )
fi
if [ -s "$WORKSPACE/fuse-bpf.fragment" ]; then
  FRAGMENTS+=( "$WORKSPACE/fuse-bpf.fragment" )
fi

echo "[*] merging fragments"
# Merge onto the generated gki_defconfig .config, not onto the vendor fragment:
# merge_config.sh uses its first argument as the base file. Passing the vendor
# fragment as the base discarded every gki_defconfig value (including KPROBES,
# which KernelSU depends on).
KCONFIG_CONFIG="$OUT_DIR/.config" \
  "$KERNEL_ROOT/scripts/kconfig/merge_config.sh" -m -r -y "$OUT_DIR/.config" "${FRAGMENTS[@]}"

echo "[*] resolving dependencies with olddefconfig"
make "${MAKE_ARGS[@]}" olddefconfig

echo "[*] key config checks"
CHECKS=( CONFIG_TMPFS_XATTR=y )

if [ "$FEATURE_KSU_SUSFS" = yes ]; then
  if ! grep -qx 'CONFIG_KSU=y' "$OUT_DIR/.config"; then
    echo "--- $ROOT_FLAVOR diagnostics ---" >&2
    grep -n 'CONFIG_KSU' "$OUT_DIR/.config" || true
    grep -n 'CONFIG_KPROBES\|CONFIG_EXT4_FS' "$OUT_DIR/.config" || true
    grep -n 'kernelsu' "$KERNEL_ROOT/drivers/Kconfig" || true
    ls -ld "$KERNEL_ROOT/drivers/kernelsu" || true
    readlink -f "$KERNEL_ROOT/drivers/kernelsu" || true
    ls -l "$KERNEL_ROOT/drivers/kernelsu/Kconfig" || true
    grep -n 'config KSU' "$KERNEL_ROOT/drivers/kernelsu/Kconfig" || true
  fi
  CHECKS+=( CONFIG_KSU=y CONFIG_KSU_SUSFS=y )
fi
if [ "$FEATURE_BBG" = yes ]; then     CHECKS+=( CONFIG_BBG=y );     fi
if [ "$FEATURE_NOMOUNT" = yes ]; then CHECKS+=( CONFIG_NOMOUNT=y ); fi
if [ "$FEATURE_BBR" = yes ]; then     CHECKS+=( CONFIG_TCP_CONG_BBR3=y ); fi
if [ "$FEATURE_NTSYNC" = yes ]; then  CHECKS+=( CONFIG_NTSYNC=y ); fi
if [ "$FEATURE_NETWORKING" = yes ]; then CHECKS+=( CONFIG_WIREGUARD=y ); fi
if [ "$FEATURE_CIFS" = yes ]; then    CHECKS+=( CONFIG_CIFS=y ); fi
if [ "$FEATURE_BPF_BTF" = yes ]; then CHECKS+=( CONFIG_DEBUG_INFO_BTF=y ); fi

for opt in "${CHECKS[@]}"; do
  grep -qx "$opt" "$OUT_DIR/.config" || { echo "missing $opt in .config" >&2; exit 1; }
done
echo "[+] .config ready at $OUT_DIR/.config"
