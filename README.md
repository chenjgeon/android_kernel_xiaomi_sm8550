# Features

- **Root manager:** KernelSU-Next (`pershoot/KernelSU-Next` `dev-susfs`) with a matching manager APK; SukiSU Nova (`builtin`, with built-in SUSFS glue) is selectable as an alternative root flavor, and a rootless build option is available.
- **SUSFS4KSU v2.4.0:** Kernel-level root and detection hiding shared by both root flavors — `sus_path`, `sus_mount`, `sus_kstat`, `sus_map`, `uname` and cmdline/bootconfig spoofing, hidden KSU/SUSFS symbols, open redirect, priority UID filter, and SUSFS logging.
- **NoMount:** `fs/nomount` kernel integration (`CONFIG_NOMOUNT=y`) with OverlayFS; Mountify is supported as a userspace companion module.
- **Baseband Guard (BBG):** LSM integration (`CONFIG_BBG=y`) added to `CONFIG_LSM`.
- **BBR / BBRv3:** 5.15 BBRv3 backport (`CONFIG_TCP_CONG_BBR3=y`) with `bbr` as the default TCP congestion control.
- **Networking extras:** WireGuard, ipset sets and `xt_set`, netfilter helpers (`REJECT`, `LOG`, `addrtype`, `recent`, IPv6 NAT/masquerade, TTL/HL), `CONNMARK`, and FQ / FQ-CoDel / CAKE qdiscs.
- **CIFS / SMB:** In-kernel CIFS filesystem with POSIX extensions and xattrs.
- **DroidSpaces support:** PID/user/IPC namespaces, SysV IPC, POSIX message queues, OverlayFS, tmpfs xattrs/POSIX ACLs, MACVLAN, and the netfilter helpers required by DroidSpaces.
- **BPF / eBPF / BTF:** BPF syscall and events, kprobe/uprobe events, `CONFIG_DEBUG_INFO_BTF` (pahole 1.31), and `CONFIG_FUSE_BPF` when declared by the kernel tree.
- **NTSync:** 5.15 NTSync driver with compatibility patches (`CONFIG_NTSYNC=y`).
- **Filesystem base:** `CONFIG_TMPFS_XATTR`, tmpfs and filesystem POSIX ACLs, and built-in ext4.
- **Link configuration:** Clang ThinLTO with CFI enabled (`CONFIG_LTO_CLANG_THIN=y`, `CONFIG_CFI_CLANG=y`).
- **Hardening patches:** `gki_ptrace.patch` (5.15 `ptrace_notify()` signature fix) and `unicode_bypass_fix_6.1-.patch` (UTF-8 empty-decomposition filename-filter bypass fix).
- **Optional performance patch stack:** 26 5.15-adapted patches for memory management, wakeups, f2fs/ext4, networking and log-spam reduction — off by default and toggleable in the build workflow.
