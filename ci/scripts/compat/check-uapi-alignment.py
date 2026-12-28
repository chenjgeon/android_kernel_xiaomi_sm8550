#!/usr/bin/env python3
"""Verify KernelSU-Next kernel UAPI version aligns with the bundled manager.

The kernel reports KERNEL_SU_UAPI_VERSION from drivers/kernelsu/uapi/supercall.h
(pinned via KSU_COMMIT); the bundled manager APK is built from the upstream
KernelSU-Next `dev` merge base (KSU_UPSTREAM_BASE / KSU_MANAGER_RUN_ID). If the
two UAPI versions differ, KernelSU refuses to start.

Checks:
  1. UAPI version at KSU_COMMIT (pershoot dev-susfs) == UAPI version at
     KSU_UPSTREAM_BASE (upstream dev).
  2. KSU_MANAGER_RUN_ID's head_sha == KSU_UPSTREAM_BASE.
  3. Optionally, a local kernel checkout's drivers/kernelsu/uapi/supercall.h
     matches the pinned UAPI version.

Usage: check-uapi-alignment.py [--kernel-dir DIR] [--json FILE]
"""
import argparse
import json
import os
import pathlib
import re
import urllib.request

APPLY_PATCHES = pathlib.Path(__file__).resolve().parents[1] / "apply-patches.sh"
FETCH_MANAGER = pathlib.Path(__file__).resolve().parents[1] / "fetch-root-manager.sh"
UAPI_FILE = "uapi/supercall.h"


def grab(path, pattern):
    m = re.search(pattern, path.read_text(encoding="utf-8"), re.M)
    return m.group(1).strip() if m else None


def uapi_version(text):
    m = re.search(r"KERNEL_SU_UAPI_VERSION\s*=\s*(\d+)", text)
    return int(m.group(1)) if m else None


def fetch(url):
    headers = {"User-Agent": "opencode"}
    token = os.environ.get("GH_TOKEN") or os.environ.get("GITHUB_TOKEN")
    if token and "github.com" in url:
        headers["Authorization"] = f"Bearer {token}"
    req = urllib.request.Request(url, headers=headers)
    with urllib.request.urlopen(req, timeout=30) as resp:
        return resp.read().decode("utf-8")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--kernel-dir", default="")
    ap.add_argument("--json", default="")
    args = ap.parse_args()

    ksu_commit = os.environ.get("KSU_COMMIT") or grab(APPLY_PATCHES, r'^KSU_COMMIT="\$\{KSU_COMMIT:-([0-9a-f]{40})\}"')
    ksu_base = os.environ.get("KSU_UPSTREAM_BASE") or grab(APPLY_PATCHES, r'^KSU_UPSTREAM_BASE="\$\{KSU_UPSTREAM_BASE:-([0-9a-f]{40})\}"')
    run_id = os.environ.get("KSU_MANAGER_RUN_ID") or grab(FETCH_MANAGER, r'^KSU_MANAGER_RUN_ID="\$\{KSU_MANAGER_RUN_ID:-(\d+)\}"')
    apk_sha = grab(FETCH_MANAGER, r'^KSU_MANAGER_APK_SHA256="\$\{KSU_MANAGER_APK_SHA256:-([0-9a-f]{64})\}"')
    missing = [name for name, val in (("KSU_COMMIT", ksu_commit),
                                      ("KSU_UPSTREAM_BASE", ksu_base),
                                      ("KSU_MANAGER_RUN_ID", run_id),
                                      ("KSU_MANAGER_APK_SHA256", apk_sha)) if not val]
    if missing:
        raise SystemExit("missing pins: " + ", ".join(missing))

    pin_uapi = uapi_version(fetch(
        f"https://raw.githubusercontent.com/pershoot/KernelSU-Next/{ksu_commit}/{UAPI_FILE}"))
    base_uapi = uapi_version(fetch(
        f"https://raw.githubusercontent.com/KernelSU-Next/KernelSU-Next/{ksu_base}/{UAPI_FILE}"))
    run = json.loads(fetch(
        f"https://api.github.com/repos/KernelSU-Next/KernelSU-Next/actions/runs/{run_id}"))
    run_sha = run.get("head_sha", "")

    local_uapi = None
    if args.kernel_dir:
        local = pathlib.Path(args.kernel_dir) / "drivers/kernelsu/uapi/supercall.h"
        if local.is_file():
            local_uapi = uapi_version(local.read_text(encoding="utf-8"))

    checks = {
        "pin_uapi": pin_uapi,
        "base_uapi": base_uapi,
        "manager_run_head_sha": run_sha,
        "manager_apk_sha256": apk_sha,
        "local_uapi": local_uapi,
    }
    errors = []
    if pin_uapi is None or base_uapi is None:
        errors.append("could not read KERNEL_SU_UAPI_VERSION from pin or upstream base")
    elif pin_uapi != base_uapi:
        errors.append(f"UAPI mismatch: KSU_COMMIT={pin_uapi} vs KSU_UPSTREAM_BASE={base_uapi}")
    if not run_sha.startswith(ksu_base):
        errors.append(f"manager run {run_id} head {run_sha[:12]} != KSU_UPSTREAM_BASE {ksu_base[:12]}")
    if local_uapi is not None and local_uapi != pin_uapi:
        errors.append(f"local kernel UAPI {local_uapi} != pinned UAPI {pin_uapi}")

    report = {"aligned": not errors, "errors": errors, **checks}
    if args.json:
        pathlib.Path(args.json).write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")
    print(f"KernelSU UAPI: pin={pin_uapi} upstream_base={base_uapi} "
          f"manager_run={run_sha[:12]} local={local_uapi}")
    for err in errors:
        print(f"[ERROR] {err}")
    if errors:
        raise SystemExit(1)
    print("[+] KernelSU UAPI alignment OK")


if __name__ == "__main__":
    main()
