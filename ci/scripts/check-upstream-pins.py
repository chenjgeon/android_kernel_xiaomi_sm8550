#!/usr/bin/env python3
"""Check every upstream pin used by the vermeer kernel build.

Reports SUSFS4KSU, KernelSU-Next, SukiSU Nova, NoMount, Baseband Guard,
WildKernels 5.15 patches and the LineageOS parent branch, plus KernelSU UAPI
alignment with the bundled manager. Never fails the workflow on upstream API
errors; emits a JSON report and optional GITHUB_OUTPUT key/value pairs.

Usage: check-upstream-pins.py --json upstream-pins.json [--github-output FILE]
"""
import argparse
import json
import os
import pathlib
import re
import subprocess
import sys
import urllib.error
import urllib.parse
import urllib.request

CI = pathlib.Path(__file__).resolve().parents[1]
APPLY_PATCHES = CI / "scripts/apply-patches.sh"
FETCH_MANAGER = CI / "scripts/fetch-root-manager.sh"
COMPAT = CI / "scripts/compat"
VENDORED = CI / "patches/5.15"


def grab(path, pattern):
    m = re.search(pattern, path.read_text(encoding="utf-8"), re.M)
    return m.group(1).strip() if m else None


def fetch(url, token=None):
    headers = {"User-Agent": "opencode"}
    if token and "github.com" in url:
        headers["Authorization"] = f"Bearer {token}"
    req = urllib.request.Request(url, headers=headers)
    with urllib.request.urlopen(req, timeout=30) as resp:
        return resp.read().decode("utf-8")


def github_branch(token, repo, branch):
    data = json.loads(fetch(f"https://api.github.com/repos/{repo}/commits/{urllib.parse.quote(branch, safe='')}", token))
    c = data.get("commit", {})
    return {
        "sha": data.get("sha", ""),
        "title": c.get("message", "").splitlines()[0] if c.get("message") else "",
        "date": c.get("committer", {}).get("date", ""),
        "url": data.get("html_url", ""),
    }


def gitlab_branch(project, branch):
    url = ("https://gitlab.com/api/v4/projects/" + urllib.parse.quote(project, safe="")
           + "/repository/branches/" + urllib.parse.quote(branch, safe=""))
    data = json.loads(fetch(url))
    c = data.get("commit") or {}
    return {
        "sha": c.get("id", ""),
        "title": c.get("title", ""),
        "date": c.get("created_at", ""),
        "url": c.get("web_url", ""),
    }


def blob_map(token, repo, branch):
    data = json.loads(fetch(f"https://api.github.com/repos/{repo}/git/trees/{urllib.parse.quote(branch, safe='')}?recursive=1", token))
    return {e["path"]: e["sha"] for e in data.get("tree", []) if e.get("type") == "blob"}


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--json", default="upstream-pins.json")
    ap.add_argument("--github-output", default=os.environ.get("GITHUB_OUTPUT", ""))
    ap.add_argument("--summary", action="store_true", help="print Markdown job summary")
    ap.add_argument("--issue-body", action="store_true", help="print Markdown issue body for non-SUSFS drift")
    args = ap.parse_args()

    token = os.environ.get("GH_TOKEN") or os.environ.get("GITHUB_TOKEN")

    def pin(name, source=APPLY_PATCHES):
        return grab(source, r'^' + name + r'="\$\{' + name + r':-([^"]+)\}"')

    sufsfs_sha = pin("SUSFS_COMMIT")
    sufsfs_branch = grab(APPLY_PATCHES, r'^SUSFS_BRANCH="([^"]+)"')
    sufsfs_repo = grab(APPLY_PATCHES, r'^SUSFS_REPO="([^"]+)"')
    ksu_sha = pin("KSU_COMMIT")
    ksu_branch = grab(APPLY_PATCHES, r'^KSU_BRANCH="([^"]+)"')
    ksu_repo = grab(APPLY_PATCHES, r'^KSU_REPO="([^"]+)"')
    nova_sha = pin("NOVA_COMMIT")
    nova_branch = grab(APPLY_PATCHES, r'^NOVA_BRANCH="([^"]+)"')
    nova_repo = grab(APPLY_PATCHES, r'^NOVA_REPO="([^"]+)"')
    nomount_sha = pin("NOMOUNT_COMMIT")
    nomount_repo = grab(APPLY_PATCHES, r'^NOMOUNT_REPO="([^"]+)"')
    bbg_sha = pin("BBG_COMMIT")
    bbg_repo = grab(APPLY_PATCHES, r'^BBG_REPO="([^"]+)"')
    manager_run = pin("KSU_MANAGER_RUN_ID", FETCH_MANAGER)
    manager_sha = pin("KSU_MANAGER_APK_SHA256", FETCH_MANAGER)

    components = {}
    errors = []

    def gh_repo(url):
        return re.sub(r"^https?://github\.com/", "", url).removesuffix(".git")

    # GitLab-hosted SUSFS4KSU.
    try:
        project = re.sub(r"^https?://gitlab\.com/", "", sufsfs_repo).removesuffix(".git")
        latest = gitlab_branch(project, sufsfs_branch)
        components["susfs"] = {"pinned": sufsfs_sha, "branch": sufsfs_branch,
                               "latest": latest["sha"], "title": latest["title"],
                               "date": latest["date"], "url": latest["url"],
                               "behind": latest["sha"] != sufsfs_sha}
    except (urllib.error.URLError, ValueError, KeyError) as e:
        errors.append(f"susfs: {e}")

    # GitHub-hosted root / feature pins.
    gh_pins = [
        ("kernelsu-next", ksu_repo, ksu_branch, ksu_sha),
        ("sukisu-nova", nova_repo, nova_branch, nova_sha),
        ("nomount", nomount_repo, "dev", nomount_sha),
        ("baseband-guard", bbg_repo, "main", bbg_sha),
    ]
    for name, repo, branch, pinned in gh_pins:
        try:
            latest = github_branch(token, gh_repo(repo), branch)
            components[name] = {"pinned": pinned, "branch": branch,
                                "latest": latest["sha"], "title": latest["title"],
                                "date": latest["date"], "url": latest["url"],
                                "behind": latest["sha"] != pinned}
        except (urllib.error.URLError, ValueError, KeyError) as e:
            errors.append(f"{name}: {e}")

    # Vendored 5.15 patches vs WildKernels/kernel_patches main.
    try:
        upstream = blob_map(token, "WildKernels/kernel_patches", "main")
        local = {("5.15/" + str(p.relative_to(VENDORED)).replace("\\", "/")): p
                 for p in VENDORED.rglob("*") if p.is_file()}
        differing = sorted(up for up, p in local.items()
                           if up in upstream and hashlib_blob(p) != upstream[up])
        missing = sorted(up for up in local if up not in upstream)
        components["kernel_patches"] = {
            "pinned": f"{len(local)} vendored 5.15 patches",
            "branch": "main",
            "latest": "WildKernels/kernel_patches@main",
            "differing": differing,
            "not_upstream": missing,
            "behind": bool(differing or missing),
        }
    except (urllib.error.URLError, ValueError, KeyError) as e:
        errors.append(f"kernel_patches: {e}")

    # LineageOS parent (informational: detect new stable sublevel merges).
    try:
        parent = github_branch(token, "LineageOS/android_kernel_xiaomi_sm8550", "lineage-24.0")
        fork_sha = os.environ.get("GITHUB_SHA", "")
        compare = {}
        if fork_sha:
            try:
                compare = json.loads(fetch(
                    f"https://api.github.com/repos/LineageOS/android_kernel_xiaomi_sm8550/compare/{parent['sha']}...{fork_sha}",
                    token))
            except urllib.error.HTTPError as e:
                # The fork SHA is not present in the upstream repo; skip the comparison.
                if e.code != 404:
                    raise
        components["lineage_parent"] = {
            "pinned": fork_sha[:12] or "unknown",
            "branch": "lineage-24.0",
            "latest": parent["sha"],
            "title": parent["title"],
            "date": parent["date"],
            "url": parent["url"],
            "behind": compare.get("status") == "behind",
            "informational": True,
        }
    except (urllib.error.URLError, ValueError, KeyError) as e:
        errors.append(f"lineage_parent: {e}")

    # KernelSU UAPI / manager alignment gate.
    uapi = {"aligned": None, "errors": []}
    try:
        proc = subprocess.run([sys.executable, str(COMPAT / "check-uapi-alignment.py")],
                              capture_output=True, text=True, check=False)
        uapi = {"aligned": proc.returncode == 0,
                "errors": [line for line in proc.stdout.splitlines() if line.startswith("[ERROR]")],
                "details": proc.stdout.strip()}
    except OSError as e:
        errors.append(f"uapi: {e}")

    outdated = sorted(name for name, c in components.items() if c.get("behind"))
    non_susfs = [name for name in outdated if name != "susfs"]
    any_update = bool(outdated) or uapi["aligned"] is False
    report = {
        "components": components,
        "uapi_alignment": uapi,
        "outdated": outdated,
        "non_susfs_outdated": non_susfs,
        "any_update_available": any_update,
        "errors": errors,
        "manager_run_id": manager_run,
        "manager_apk_sha256": manager_sha,
    }
    pathlib.Path(args.json).write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")

    outputs = {
        "any_update_available": "true" if any_update else "false",
        "non_susfs_update": "true" if (non_susfs or uapi["aligned"] is False) else "false",
        "outdated_components": ",".join(outdated),
        "uapi_aligned": "false" if uapi["aligned"] is False else "true",
        "check_errors": str(len(errors)),
    }
    if args.github_output:
        with open(args.github_output, "a", encoding="utf-8") as f:
            for k, v in outputs.items():
                f.write(f"{k}={v}\n")

    if args.summary:
        print("### All upstream pins")
        print("")
        print("| Component | Pinned | Latest | Status |")
        print("|---|---|---|---|")
        for name, c in components.items():
            status = "behind" if c.get("behind") else "current"
            print("| %s | `%s` | `%s` | %s |" % (
                name, str(c["pinned"])[:12], str(c["latest"])[:12], status))
        print("| uapi_alignment | - | - | %s |" % (
            "OK" if uapi["aligned"] else "MISMATCH"))
        return 0

    if args.issue_body:
        lines = ["Upstream pin drift detected outside SUSFS:", ""]
        for name, c in components.items():
            if c.get("behind"):
                lines.append("- `%s`: pinned `%s` -> latest `%s` (%s)" % (
                    name, str(c["pinned"])[:12], str(c["latest"])[:12], c.get("url", "")))
        if not uapi["aligned"]:
            lines += ["", "KernelSU UAPI / manager alignment errors:", ""]
            lines += ["- " + e for e in uapi["errors"]]
        lines += [
            "",
            "Update pins in `ci/scripts/apply-patches.sh` / `ci/scripts/fetch-root-manager.sh`.",
            "KernelSU-Next bumps must keep `KSU_UPSTREAM_BASE`, `KSU_MANAGER_RUN_ID`, "
            "`KSU_MANAGER_APK_SHA256` and `KERNEL_SU_UAPI_VERSION` aligned.",
        ]
        print("\n".join(lines))
        return 0

    print("=== Upstream pin status ===")
    for name, c in components.items():
        state = "BEHIND" if c.get("behind") else "current"
        print(f"  {name:16} {state:8} pinned={str(c['pinned'])[:12]:12} latest={str(c['latest'])[:12]}")
    print(f"  uapi_alignment   {'OK' if uapi['aligned'] else 'MISMATCH'}")
    for err in errors:
        print(f"::warning::{err}")
    return 0


def hashlib_blob(path):
    import hashlib
    h = hashlib.sha1()
    data = path.read_bytes()
    h.update(f"blob {len(data)}\0".encode())
    h.update(data)
    return h.hexdigest()


if __name__ == "__main__":
    raise SystemExit(main())
