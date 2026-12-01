#!/usr/bin/env bash
# Normalize optional feature toggles for the vermeer kernel build.
#
# Every toggle accepts: true/false, yes/no, 1/0, on/off. Anything else is "no".
# Source this file from build scripts; it exports canonical FEATURE_* variables.
#
# Defaults are chosen to match the last known-good on-device build:
# all feature groups on, optional performance patch stack off.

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

FEATURE_KSU_SUSFS="$(normalize_feature "${FEATURE_KSU_SUSFS:-}" yes)"
FEATURE_NOMOUNT="$(normalize_feature "${FEATURE_NOMOUNT:-}" yes)"
FEATURE_BBG="$(normalize_feature "${FEATURE_BBG:-}" yes)"
FEATURE_BBR="$(normalize_feature "${FEATURE_BBR:-}" yes)"
FEATURE_BPF_BTF="$(normalize_feature "${FEATURE_BPF_BTF:-}" yes)"
FEATURE_NTSYNC="$(normalize_feature "${FEATURE_NTSYNC:-}" yes)"
FEATURE_CIFS="$(normalize_feature "${FEATURE_CIFS:-}" yes)"
FEATURE_DROIDSPACES="$(normalize_feature "${FEATURE_DROIDSPACES:-}" yes)"
FEATURE_NETWORKING="$(normalize_feature "${FEATURE_NETWORKING:-}" yes)"
FEATURE_PERFORMANCE="$(normalize_feature "${FEATURE_PERFORMANCE:-}" "${APPLY_PERFORMANCE:-no}")"

# Backwards-compatible alias used by apply-patches.sh.
APPLY_PERFORMANCE="$FEATURE_PERFORMANCE"

export FEATURE_KSU_SUSFS FEATURE_NOMOUNT FEATURE_BBG FEATURE_BBR \
       FEATURE_BPF_BTF FEATURE_NTSYNC FEATURE_CIFS FEATURE_DROIDSPACES \
       FEATURE_NETWORKING FEATURE_PERFORMANCE APPLY_PERFORMANCE

feature_summary() {
  printf 'KernelSU-Next + SUSFS : %s\n' "$FEATURE_KSU_SUSFS"
  printf 'NoMount               : %s\n' "$FEATURE_NOMOUNT"
  printf 'Baseband Guard        : %s\n' "$FEATURE_BBG"
  printf 'BBR / BBRv3           : %s\n' "$FEATURE_BBR"
  printf 'BPF / BTF / eBPF      : %s\n' "$FEATURE_BPF_BTF"
  printf 'NTSync                : %s\n' "$FEATURE_NTSYNC"
  printf 'CIFS                  : %s\n' "$FEATURE_CIFS"
  printf 'DroidSpaces           : %s\n' "$FEATURE_DROIDSPACES"
  printf 'Networking extras     : %s\n' "$FEATURE_NETWORKING"
  printf 'Performance patches   : %s\n' "$FEATURE_PERFORMANCE"
}
