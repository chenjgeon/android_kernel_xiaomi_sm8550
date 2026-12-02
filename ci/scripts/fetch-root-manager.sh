#!/usr/bin/env bash
# Fetch the root-manager APK that matches the selected kernel root flavor and
# drop it into the release staging directory.
#
#   kernelsu-next  KernelSU-Next manager built at the upstream commit the
#                  kernel reports its version from (pershoot dev-susfs merge
#                  base). GitHub artifacts expire after ~90 days, so the pinned
#                  run is tried first and the latest dev manager is used as a
#                  fallback.
#   sukisu-nova    Official SukiSU Nova arm64-v8a manager APK from the v3.0.0
#                  release (package com.sukisu.nova).
#   none           Nothing to bundle.
#
# Usage:
#   bash fetch-root-manager.sh --flavor kernelsu-next --out /path/to/release
set -euo pipefail

FLAVOR=""
OUT_DIR=""

log()  { printf '\033[1;32m[*]\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m[!]\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[1;31m[ERROR]\033[0m %s\n' "$*" >&2; exit 1; }

# Pins. KSU_MANAGER_RUN_ID is the upstream manager CI run built from
# KSU_UPSTREAM_BASE in apply-patches.sh (the pershoot dev-susfs merge base).
# Bump both together when KSU_COMMIT moves.
KSU_MANAGER_RUN_ID="${KSU_MANAGER_RUN_ID:-45856606379}"
KSU_MANAGER_ARTIFACT="${KSU_MANAGER_ARTIFACT:-manager}"
KSU_MANAGER_APK_SHA256="${KSU_MANAGER_APK_SHA256:-39b7cfdcde72cfb4beeaa9ade7ee854715437de7b6c3bf784388fb675e0bbe7d}"
KSU_MANAGER_FALLBACK_URL="${KSU_MANAGER_FALLBACK_URL:-https://nightly.link/KernelSU-Next/KernelSU-Next/workflows/build-manager-ci.yml/dev/manager.zip}"

NOVA_APK_URL="${NOVA_APK_URL:-https://github.com/SukiSU-Nova/SukiSU-Nova/releases/download/v3.0.0/SukiSU_Nova_v3.0.0_35000-arm64-v8a-release.apk}"
NOVA_APK_SHA256="${NOVA_APK_SHA256:-1202adb835a64d8b3df703da7884a2966f8728c131cffb29fb5f48d31d81ac85}"

while [ $# -gt 0 ]; do
  case "$1" in
    --flavor) FLAVOR="$2"; shift 2 ;;
    --out)    OUT_DIR="$2"; shift 2 ;;
    *) die "unknown argument: $1" ;;
  esac
done

[ -n "$FLAVOR" ] || die "--flavor is required"
[ -n "$OUT_DIR" ] || die "--out is required"
mkdir -p "$OUT_DIR"

download() {
  local url="$1" dest="$2"
  curl -fL --retry 6 --retry-delay 5 --retry-all-errors \
    --connect-timeout 30 --max-time 900 -o "$dest" "$url"
}

sha256_of() {
  sha256sum "$1" | awk '{print $1}'
}

report() {
  local apk="$1"
  local name size hash
  name="$(basename "$apk")"
  size="$(du -h "$apk" | awk '{print $1}')"
  hash="$(sha256_of "$apk")"
  log "root manager APK: $name ($size, sha256 $hash)"
  if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
    {
      echo "### Root manager APK"
      echo ""
      echo "- Flavor: \`$FLAVOR\`"
      echo "- File: \`$name\`"
      echo "- SHA-256: \`$hash\`"
    } >> "$GITHUB_STEP_SUMMARY"
  fi
}

fetch_kernelsu_next() {
  local tmp zip apk hash
  tmp="$OUT_DIR/.manager-tmp"
  rm -rf "$tmp"
  mkdir -p "$tmp"
  zip="$tmp/manager.zip"
  apk=""

  # Nightly.link is the primary mirror; if it is down, ask the GitHub API for
  # the artifact id directly. Both paths return the same immutable artifact.
  fetch_pinned_artifact() {
    download "https://nightly.link/KernelSU-Next/KernelSU-Next/actions/runs/${KSU_MANAGER_RUN_ID}/${KSU_MANAGER_ARTIFACT}.zip" "$zip" && return 0
    [ -n "${GH_TOKEN:-}" ] && command -v gh >/dev/null 2>&1 || return 1
    local id
    id="$(gh api "repos/KernelSU-Next/KernelSU-Next/actions/runs/${KSU_MANAGER_RUN_ID}/artifacts" \
      --jq ".artifacts[] | select(.name == \"${KSU_MANAGER_ARTIFACT}\") | .id" 2>/dev/null | head -n1)"
    [ -n "$id" ] || return 1
    log "nightly.link failed; downloading artifact $id via GitHub API"
    gh api "repos/KernelSU-Next/KernelSU-Next/actions/artifacts/${id}/zip" > "$zip" || return 1
  }

  log "downloading KernelSU-Next manager from $KSU_MANAGER_ARTIFACT artifact of run $KSU_MANAGER_RUN_ID"
  if fetch_pinned_artifact; then
    unzip -oq "$zip" -d "$tmp/apk" || die "could not extract $KSU_MANAGER_ARTIFACT.zip"
    apk="$(find "$tmp/apk" -type f -name '*.apk' -print -quit)"
    [ -n "$apk" ] || die "no .apk inside $KSU_MANAGER_ARTIFACT.zip"
    hash="$(sha256_of "$apk")"
    if [ -n "$KSU_MANAGER_APK_SHA256" ] && [ "$hash" != "$KSU_MANAGER_APK_SHA256" ]; then
      die "KernelSU-Next manager hash mismatch: expected $KSU_MANAGER_APK_SHA256, got $hash"
    fi
    log "using pinned manager build (run $KSU_MANAGER_RUN_ID)"
  else
    warn "pinned manager artifact is unavailable (expired?); using the latest upstream dev manager"
    download "$KSU_MANAGER_FALLBACK_URL" "$zip" || die "could not download a KernelSU-Next manager APK"
    unzip -oq "$zip" -d "$tmp/apk" || die "could not extract the fallback manager zip"
    apk="$(find "$tmp/apk" -type f -name '*.apk' -print -quit)"
    [ -n "$apk" ] || die "no .apk inside the fallback manager zip"
    warn "bundled $(basename "$apk") instead of the pinned build; confirm its UAPI matches the kernel"
  fi

  cp -f "$apk" "$OUT_DIR/$(basename "$apk")"
  report "$OUT_DIR/$(basename "$apk")"
  rm -rf "$tmp"
}

fetch_sukisu_nova() {
  local dest
  dest="$OUT_DIR/$(basename "$NOVA_APK_URL")"
  log "downloading SukiSU Nova manager APK"
  download "$NOVA_APK_URL" "$dest" || die "could not download the SukiSU Nova manager APK"
  [ "$(sha256_of "$dest")" = "$NOVA_APK_SHA256" ] || \
    die "SukiSU Nova manager hash mismatch (expected $NOVA_APK_SHA256)"
  report "$dest"
}

case "$FLAVOR" in
  kernelsu-next) fetch_kernelsu_next ;;
  sukisu-nova)   fetch_sukisu_nova ;;
  none)          log "root flavor is none; not bundling a manager APK" ;;
  *)             die "unknown root flavor: $FLAVOR" ;;
esac
