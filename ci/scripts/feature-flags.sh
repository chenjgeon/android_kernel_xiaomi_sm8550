#!/usr/bin/env bash
# Normalize optional feature toggles for the vermeer kernel build.
#
# Every toggle accepts: true/false, yes/no, 1/0, on/off. Anything else is "no".
# Source this file from build scripts; it exports canonical FEATURE_* variables.
#
# Root manager is a single choice, not a checkbox:
#   kernelsu-next  KernelSU-Next (pershoot dev-susfs) + SUSFS
#   sukisu-nova    SukiSU Nova (builtin SUSFS) + SUSFS
#   none           no root implementation and no SUSFS
#
# Defaults are chosen to match the last known-good on-device build:
# KernelSU-Next, all feature groups on, optional performance patch stack off.

feature_yes() {
  local value="${1:-}"
  case "${value,,}" in
    1|yes|true|on) printf 'yes' ;;
    *)             printf 'no' ;;
  esac
}

normalize_feature() {
  local value="$1" default="$2"
  [ -n "$value" ] || value="$default"
  feature_yes "$value"
}

normalize_root_flavor() {
  local value="${1:-}" susfs_default="${2:-yes}"
  case "${value,,}" in
    '')
      if [ "$(feature_yes "$susfs_default")" = yes ]; then
        printf 'kernelsu-next'
      else
        printf 'none'
      fi
      ;;
    kernelsu-next|kernelsu|ksu|ksu-next|next|pershoot) printf 'kernelsu-next' ;;
    sukisu-nova|sukisu|nova|sukisu-ultra|ultra)         printf 'sukisu-nova' ;;
    none|no|false|off|0)                               printf 'none' ;;
    *)
      printf '[ERROR] unknown root flavor: %s (use kernelsu-next, sukisu-nova or none)\n' "$value" >&2
      return 1
      ;;
  esac
}

# ROOT_FLAVOR is the source of truth. FEATURE_KSU_SUSFS stays as the
# backwards-compatible switch used by apply-patches.sh / merge-config.sh and
# by local invocations that only set FEATURE_KSU_SUSFS=yes|no.
ROOT_FLAVOR="$(normalize_root_flavor "${ROOT_FLAVOR:-}" "${FEATURE_KSU_SUSFS:-yes}")"
if [ "$ROOT_FLAVOR" = none ]; then
  FEATURE_KSU_SUSFS=no
else
  FEATURE_KSU_SUSFS=yes
fi

FEATURE_NOMOUNT="$(normalize_feature "${FEATURE_NOMOUNT:-}" yes)"
FEATURE_BBG="$(normalize_feature "${FEATURE_BBG:-}" yes)"
FEATURE_BBR="$(normalize_feature "${FEATURE_BBR:-}" yes)"
FEATURE_BPF_BTF="$(normalize_feature "${FEATURE_BPF_BTF:-}" yes)"
FEATURE_NTSYNC="$(normalize_feature "${FEATURE_NTSYNC:-}" yes)"
FEATURE_CIFS="$(normalize_feature "${FEATURE_CIFS:-}" yes)"
FEATURE_DROIDSPACES="$(normalize_feature "${FEATURE_DROIDSPACES:-}" yes)"
FEATURE_NETWORKING="$(normalize_feature "${FEATURE_NETWORKING:-}" yes)"
FEATURE_PERFORMANCE="$(normalize_feature "${FEATURE_PERFORMANCE:-}" "${APPLY_PERFORMANCE:-no}")"
FEATURE_KCONFIG_EXTRAS="$(normalize_feature "${FEATURE_KCONFIG_EXTRAS:-}" "${ENABLE_KCONFIG_EXTRAS:-no}")"

# Backwards-compatible alias used by apply-patches.sh.
APPLY_PERFORMANCE="$FEATURE_PERFORMANCE"

export ROOT_FLAVOR FEATURE_KSU_SUSFS FEATURE_NOMOUNT FEATURE_BBG FEATURE_BBR \
       FEATURE_BPF_BTF FEATURE_NTSYNC FEATURE_CIFS FEATURE_DROIDSPACES \
       FEATURE_NETWORKING FEATURE_PERFORMANCE FEATURE_KCONFIG_EXTRAS APPLY_PERFORMANCE

root_flavor_label() {
  case "$ROOT_FLAVOR" in
    kernelsu-next) printf 'KernelSU-Next + SUSFS' ;;
    sukisu-nova)   printf 'SukiSU Nova + SUSFS' ;;
    *)             printf 'no root' ;;
  esac
}

root_flavor_slug() {
  case "$ROOT_FLAVOR" in
    none) printf 'noroot' ;;
    *)    printf '%s' "$ROOT_FLAVOR" ;;
  esac
}

feature_summary() {
  printf 'Root flavor           : %s (%s)\n' "$ROOT_FLAVOR" "$(root_flavor_label)"
  printf 'KernelSU + SUSFS      : %s\n' "$FEATURE_KSU_SUSFS"
  printf 'NoMount               : %s\n' "$FEATURE_NOMOUNT"
  printf 'Baseband Guard        : %s\n' "$FEATURE_BBG"
  printf 'BBR / BBRv3           : %s\n' "$FEATURE_BBR"
  printf 'BPF / BTF / eBPF      : %s\n' "$FEATURE_BPF_BTF"
  printf 'NTSync                : %s\n' "$FEATURE_NTSYNC"
  printf 'CIFS                  : %s\n' "$FEATURE_CIFS"
  printf 'DroidSpaces           : %s\n' "$FEATURE_DROIDSPACES"
  printf 'Networking extras     : %s\n' "$FEATURE_NETWORKING"
  printf 'Performance patches   : %s\n' "$FEATURE_PERFORMANCE"
  printf 'Kconfig extras        : %s\n' "$FEATURE_KCONFIG_EXTRAS"
}
