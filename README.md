# 🇺🇸 Run Official ARM64 Google Gemini.app on Linux AVX1 (`apfelkern` + `maclator`)

**Languages:** 🇺🇸 **English** | [🇹🇼 繁體中文](README_zh.md) | [🇯🇵 日本語](README_ja.md)

> **Verified Live Baseline**:
> - **Hardware**: ThinkPad Edge E430c — Intel Core i7-3612QM (Ivy Bridge, **AVX1 only**, no AVX2/FMA), 16 GB RAM + 4 GB zstd `zram0`, Intel HD Graphics 4000 (Mesa 25.2.6, OpenGL 4.2 Core).
> - **Host OS**: antiX Linux (`6.6.119-antix.1-amd64-smp` x86_64).
> - **Layer 1 (`apfelkern`)**: `ikernel_avx1_cpufamily` running **macOS 26.6.2 (Build `25G83`)** x86_64 userland on RAM `overlayfs` + persistent bind-mounts (`persist_darwin/`), streamed via TCP `:27042` (`macos_gtk_view.py`).
> - **Layer 2 (`maclator`)**: no-AVX2 build `maclator_gemini_v4` running official ARM64 **`Gemini.app` (`1.159.5.1849`)** with `--no-gpu --sysroot /opt/maclator-sysroot/25G83__Mac14,2`.
>
> **Measured Results**:
> - `WindowServer` CPU: **`99%–115.7%` (frozen recursion) → `7.8%–17.8%` (main thread `0.0%`)**
> - `OmahaService` RPC: **`60 s (-1001 timeout)` → `< 1.5 s`**
> - `ListConversationTurns` RPC: **`43.4 s` → `618.33 ms`**
> - Zero `SecurityAgent` popups, auto-login persistence across reboots, skips `Chromium.real` (~2.5 GB RAM saved), end-to-end **`"hi"` → `"Hi! How can I help you today?"`** verified visually and by OCR.

> **Legal Notice**: This repository contains **NO Apple or Google proprietary binaries** (no macOS rootfs, `dyld_shared_cache`, `Chromium.app`, or `Gemini.app`). Users must supply their own legally obtained copies. Companion repo for **native Intel x86_64 macOS 15.6 (`24G90`)**: **[gemini-arm64-macos-x86](https://github.com/obhasashare2024-namo/gemini-arm64-macos-x86)**.

---

## Table of Contents
1. [Dual-Layer Architecture & Why `25G83__Mac14,2` Is Mandatory](#1-dual-layer-architecture--why-25g83__mac142-is-mandatory)
2. [The Six Root-Cause Fixes Summary](#2-the-six-root-cause-fixes-summary)
3. [Step 1 — Host Linux Prerequisites (antiX / AVX1)](#3-step-1--host-linux-prerequisites-antix--avx1)
4. [Step 2 — Patch & Build `maclator` (No AVX2)](#4-step-2--patch--build-maclator-no-avx2)
5. [Step 3 — Build Universal Shims (`libnoglass.dylib` & `gai_shim.dylib`)](#5-step-3--build-universal-shims-libnoglassdylib--gai_shimdylib)
6. [Step 4 — Deploy Directory Layout & Persistent Bind-Mounts](#6-step-4--deploy-directory-layout--persistent-bind-mounts)
7. [Step 5 — Configure Keychain (Empty Password) & `Info.plist`](#7-step-5--configure-keychain-empty-password--infoplist)
8. [Step 6 — Boot macOS `25G83` & Launch Gemini](#8-step-6--boot-macos-25g83--launch-gemini)
9. [Why Intel HD 4000 GPU Bridging Is Not Viable](#9-why-intel-hd-4000-gpu-bridging-is-not-viable)
10. [Verify Release Assets & Checksums](#10-verify-release-assets--checksums)
11. [Tuning & Remaining Bottlenecks](#11-tuning--remaining-bottlenecks)
12. [Acknowledgments](#12-acknowledgments)

---

## 1. Dual-Layer Architecture & Why `25G83__Mac14,2` Is Mandatory

```text
+----------------------------------------------------------------------+
| Linux Host (antiX 6.6.119 x86_64, Ivy Bridge AVX1, 16G RAM + 4G zram)|
|   ├─ host_resolver.py (127.0.0.1:18053)  <-- TCP DNS for gai_shim    |
|   ├─ host_dns_proxy.py (127.0.0.1:18080) <-- HTTP/CONNECT proxy      |
|   ├─ macos_gtk_view.py (:27042)          <-- Live framebuffer viewer |
|   └─ ikernel_avx1_cpufamily (--refresh 24, RAM overlayfs + persist)  |
|        └─ Guest x86_64: macOS 26.6.2 (25G83, root-intel-2662)        |
|             ├─ WindowServer (software compositing, SkyLight 25G83)   |
|             ├─ Chromium.real (AVX1-safe, only launched for OAuth)    |
|             └─ maclator_gemini_v4 (--no-gpu --sysroot 25G83__Mac14,2)|
|                  ├─ DYLD_INSERT_LIBRARIES=libnoglass.dylib           |
|                  └─ Guest ARM64: Gemini.app (1.159.5.1849)           |
+----------------------------------------------------------------------+
```

**Critical constraint**: Because `root-intel-2662` runs macOS `26.6.2` (`25G83`) `WindowServer` / `SkyLight`, **you must use `25G83__Mac14,2`**. Mixing macOS `15.6` (`24G90__Mac14,2`) triggers `SkyLight` / `Dock` Mach MIG errors `-303 MIG_BAD_ID` and `-304 MIG_BAD_ARGUMENTS` (`!cgsConnection`), hanging before a window ever opens.

> **AVX1 vs AVX2 CPU Compatibility (Important)**
> - **AVX1-only CPUs** (e.g. Ivy Bridge): Only a **very limited set of macOS userland versions** can boot and run reliably (this repository's verified build is `26.6.2` / `25G83` with `ikernel_avx1_cpufamily`, non-AVX2 `maclator`, and non-AVX2 `Chromium.app`).
> - **AVX2-capable x86_64 CPUs** (Haswell and newer): Expected to run **multiple x86_64 macOS userland versions without AVX1 patches** (standard upstream `apfelkern` + standard `maclator` builds). Further LAN benchmarking on AVX2 hosts for smoothness and frame pacing is planned as a follow-up test.

---

## 2. The Six Root-Cause Fixes Summary

| # | Symptom | Root Cause | Fix in This Repo |
|---|---|---|---|
| 1 | Black screen / `trustd` CPU loop / `SIGILL` fork storm / 9.6 GB leak / 279-year clock jump | Missing `ptrace_scope=0`, stripped `user.idroid.*` xattrs, `ThumbnailsAgent` leak, AVX2 `Thorium`/Crashpad `SIGILL`, host S3 `rdtsc` reset underflowing `commpage.cpp` | `scripts/start_macos_165.sh` (disables S3 expectations via `xset`, stubs `ThumbnailsAgent` & `chrome_crashpad_handler`, preserves xattrs, sets `ptrace_scope=0`) |
| 2 | `mDNSResponder` / `dig` DNS timeout inside guest | `apfelkern` DNS daemon fails to resolve external hosts even with `/etc/resolv.conf` | `src/gai_shim.c` (`DYLD_INTERPOSE` on `getaddrinfo`/`freeaddrinfo`) + `scripts/host_resolver.py` (`:18053`) + `scripts/host_dns_proxy.py` (`:18080`) |
| 3 | `KERN_NO_SPACE` / `malloc_entropy` crash on macOS 26 | `maclator` default base `0x5_4000_0000` collides with macOS 26 `libsystem_malloc.dylib` reservation | `patches/01-loader-main-base-libmalloc.patch` & `patches/02-syscalls-libmalloc-apfelkern.patch` (`MACLATOR_FIX_LIBMALLOC=1`, `MACLATOR_MAIN_BASE`) |
| 4 | `OmahaService` `-1001` timeout (60 s) & post-OAuth RPC stall | `apfelkern` leaves 8 workloop `eventfd`s permanently `POLLIN`, starving `wl_monitor()`'s 8-event buffer (`113,984` empty wakeups / 35 s) | `patches/04-workq-manager-kq-isolation.patch` & `patches/05-workq-wl-monitor-64event-apfelkern.patch` (64-event buffer + `25 ms` backoff) |
| 5 | Keychain `-60008` after 5 min & repeated `SecurityAgent` prompts | `darwin` user's `login.keychain-db` uses **empty password `""`** (NOT host root password) with 300 s auto-lock; unsigned binary hash changes break ACL | `scripts/start_gemini_and_chromium` unlocks with `-p ""` + `no-timeout`, binds `persist_darwin/Keychains` |
| 6 | Transparent `OmnichatWindow` & `WindowServer` locked at `99%–115.7%` CPU (0–1 frames / 2.5 s) | `25G83` `SkyLight` enters infinite mutual recursion under `--no-gpu` (`0x7ff80d606ab7 <-> 0x7ff80d73dc27` or `0x7ff80d56d5dd -> 0x7ff80d56cb18 -> 0x7ff80d56ea89`) | `src/noglass_univ.m` (`libnoglass.dylib`) + `reduceTransparency`/`reduceMotion` + `NSConvolutionOverride1/2=0.01` (`WindowServer` drops to **`7.8%–17.8%`**) |

---

## 3. Step 1 — Host Linux Prerequisites (antiX / AVX1)

1. **Disable host S3 sleep** (prevents `rdtsc` reset underflowing `commpage.cpp` unsigned subtraction into year ~2305 and crashing `UserEventAgent`).
2. **Allow `ptrace` for `ikernel` `process_vm_readv`** (`mig.cpp`):
   ```bash
   echo 'kernel.yama.ptrace_scope = 0' | sudo tee /etc/sysctl.d/99-apfelkern-ptrace.conf
   sudo sysctl -p /etc/sysctl.d/99-apfelkern-ptrace.conf
   ```
3. **Preserve `user.idroid.*` extended attributes** on `root-intel-2662`! Copy only with `xattr`-preserving tools (`rsync -X` / `tar --xattrs`). Losing these causes `trustd` to spin in `EACCES -> O_RDONLY -> fcntl(0x5d) EBADF`.
4. **Use an AVX1-safe browser** inside the guest (`Chromium.app` x86_64 built without AVX2) instead of AVX2-only builds (which crash with `SIGILL rc=132` on Ivy Bridge).
5. **Recommended swap**: 4 GB `zstd` `zram0` (configured automatically by `scripts/start_macos_165.sh`).

---

## 4. Step 2 — Patch & Build `maclator` (No AVX2)

Build on an x86_64 macOS machine (do **not** pass `-C target-cpu=native` on an AVX2 host so the binary runs on Ivy Bridge AVX1):

```bash
git clone https://github.com/obhasashare2024-namo/gemini-arm64-apfelkern-avx1.git
cd gemini-arm64-apfelkern-avx1

git clone https://github.com/linuxkid473/maclator.git /tmp/maclator-165
cd /tmp/maclator-165

for p in /path/to/gemini-arm64-apfelkern-avx1/patches/*.patch; do
  echo "Applying $p"
  patch -p1 < "$p"
done

cargo build --release -p maclator
cp target/release/maclator /path/to/deploy/maclator_gemini_v4
```

Verify all 5 patches:
- `01-loader-main-base-libmalloc.patch`
- `02-syscalls-libmalloc-apfelkern.patch`
- `03-aot-safety.patch`
- `04-workq-manager-kq-isolation.patch`
- `05-workq-wl-monitor-64event-apfelkern.patch`

> **Tip**: Check `MACLATOR_MAIN_BASE`: for lightweight GUI test apps like `MaclatorCalc`, `0x180000000` works cleanly; for `Gemini.app` (`1.159.5.1849`) paired with `MACLATOR_FIX_LIBMALLOC=1`, `scripts/start_gemini_and_chromium` uses `0x540000000`.

---

## 5. Step 3 — Build Universal Shims (`libnoglass.dylib` & `gai_shim.dylib`)

On macOS (with Xcode Command Line Tools):
```bash
cd /path/to/gemini-arm64-apfelkern-avx1
chmod +x scripts/build_shims.sh
./scripts/build_shims.sh
```

Or download pre-built universal binaries directly from **[Releases `v1.0.0`](https://github.com/obhasashare2024-namo/gemini-arm64-apfelkern-avx1/releases/tag/v1.0.0)**.

What `src/noglass_univ.m` hooks (only under `#ifdef __aarch64__`, safe as a universal dylib):
- `-[NSWindow setHasShadow:]` → forced `NO`
- `-[NSWindow setOpaque:]` → forced `YES`
- `-[NSWindow setBackgroundColor:]` → forced `[NSColor windowBackgroundColor]` (solid)
- `-[NSThemeFrame _cornerMask]` → returns `nil`
- `-[CABackdropLayer setEnabled:]` → forced `NO`
- `-[CABackdropLayer setFilters:]` → forced `nil`
- `-[CALayer addAnimation:forKey:]` → no-op

> **Critical Warning**: Do **NOT** hide `CASDFLayer` (`setHidden:YES`) — on macOS `26.6.2` `25G83`, hiding `CASDFLayer` hides the entire `OmnichatWindow` interior along with the glass border! Keep `libnoglass.dylib` v2 as shipped here.

---

## 6. Step 4 — Deploy Directory Layout & Persistent Bind-Mounts

Recommended layout on an external USB SSD labeled `512evo850V` (override with `APFELKERN_BASE` & `APFELKERN_DISK_LABEL`):

```text
/mnt/512evo850V/ikernel_maclator/
├── ikernel_avx1_cpufamily              # apfelkern built with AVX1 only
├── root-intel-2662/                    # macOS 26.6.2 (25G83) rootfs (preserve user.idroid.* xattrs!)
├── maclator/
│   ├── bin/
│   │   ├── maclator_gemini_v4
│   │   ├── libnoglass.dylib
│   │   ├── gai_shim.dylib
│   │   ├── host_resolver.py
│   │   └── host_dns_proxy.py
│   └── apps/
│       ├── Gemini.app/                 # Official ARM64 Gemini.app (1.159.5.1849)
│       ├── Gemini (ARM64).app/         # Wrapper bundle (Info.plist + MacOS/maclator_gemini_v4)
│       └── Chromium.app/               # AVX1-safe x86_64 Chromium
├── maclator-sysroot/
│   └── 25G83__Mac14,2/                 # Matching ARM64e dyld_shared_cache
├── persist_darwin/
│   ├── Keychains/
│   ├── AppSupport_Gemini/
│   ├── AppSupport_Chromium/
│   ├── LaunchServices/
│   └── com.apple.universalaccess.plist # reduceTransparency=true, reduceMotion=true
├── scripts/
│   └── start_gemini_and_chromium
└── start_macos_165.sh
```

Note on `scripts/start_macos_165.sh` auto-mounting: it mounts by `LABEL=512evo850V` (`APFELKERN_DISK_LABEL`) so USB re-enumeration (`/dev/sdc1` → `/dev/sdd1`) never breaks boot.

---

## 7. Step 5 — Configure Keychain (Empty Password) & `Info.plist`

- **Password**: In `apfelkern`, the guest `darwin` user's `login.keychain-db` uses an **empty password `""`** — it does **NOT** inherit your Linux host root password.
- **Timeout fix**: Default `lock-on-sleep` timeout is `300 s`, causing `-60008`. `scripts/start_gemini_and_chromium` runs:
  ```sh
  security unlock-keychain -p "" ~/Library/Keychains/login.keychain-db
  security set-keychain-settings ~/Library/Keychains/login.keychain-db
  ```
- **Stale ACL cleanup (one-time if you rebuild `maclator_gemini_v4`)**: If an older unsigned binary created `"Gemini Safe Storage"`, `SecurityAgent` will prompt repeatedly and disable `"Always Allow"`. Back up `persist_darwin/Keychains` first, delete the stale entry once inside guest Terminal:
  ```sh
  security delete-generic-password -s "Gemini Safe Storage" ~/Library/Keychains/login.keychain-db
  ```
  Then launch your final `maclator_gemini_v4` binary and complete OAuth once.
- **Wrapper `Info.plist`**: Copy `scripts/Info.plist` to `Gemini (ARM64).app/Contents/Info.plist` (sets `CFBundleExecutable=maclator_gemini_v4` and registers `googlegemini` / `comgooglegemini`).

---

## 8. Step 6 — Boot macOS `25G83` & Launch Gemini

On the Linux host:
```bash
# Optional: override frame rate cap (default 24 Hz)
APFELKERN_REFRESH=24 bash scripts/start_macos_165.sh

# Open the live framebuffer viewer (in another terminal / X11 session)
python3 -u scripts/macos_gtk_view.py 27042
```

Inside the macOS guest Terminal:
```sh
# First-time OAuth login (starts Chromium.real alongside Gemini):
/opt/start_gemini_and_chromium --with-chromium

# Subsequent boots (skips Chromium.real once Data/user* exists, saving ~2.5 GB RAM):
/opt/start_gemini_and_chromium
```

Verify guest `WindowServer` CPU from the Linux host:
```bash
WS_PID=$(pgrep -n WindowServer)
top -H -b -n 2 -d 1 -p "$WS_PID" | grep -A 5 "PID USER" | tail -n 6
```
Expected: `WindowServer` threads around `8%–18%`, main thread `0.0%`, `Ask Gemini` accepts input and replies cleanly.

Optional automation helpers included in `scripts/`:
- `grab.py OUT.png [PORT]` — capture a raw frame from `:27042` to PNG.
- `input.py click X Y | type TEXT | key HID | combo ...` — inject normalized pointer/keyboard events (`X, Y` in `[0.0, 1.0]`).

---

## 9. Why Intel HD 4000 GPU Bridging Is Not Viable

See **[docs/GPU_BRIDGE_ANALYSIS.md](docs/GPU_BRIDGE_ANALYSIS.md)** for full captured `SkyLight` stack traces and the comparison table (`maclator --gpu`, `hasvk`, `crocus`, `lavapipe`, and NVIDIA GT 635M).

---

## 10. Verify Release Assets & Checksums

Pre-built universal shims, all 5 patches, and the sanitized script suite are hosted on **[Releases `v1.0.0`](https://github.com/obhasashare2024-namo/gemini-arm64-apfelkern-avx1/releases/tag/v1.0.0)**:
- `libnoglass.dylib` (`4f6ae50e276375cdd24645eb183f1a7bed75185c87ae2383e339f5a574ab455e`)
- `gai_shim.dylib` (`43c8d21082a688947f6c4858cde84a0aff4047250fe9be639bd74f2466c2037d`)
- `01-loader-main-base-libmalloc.patch` .. `05-workq-wl-monitor-64event-apfelkern.patch`
- `gemini-arm64-apfelkern-avx1-suite.zip`
- `SHA256SUMS.txt`

Verify locally:
```bash
sha256sum -c SHA256SUMS.txt
```

---

## 11. Tuning & Remaining Bottlenecks

- **Frame rate (`APFELKERN_REFRESH`)**: Raised from `10` (100 ms/frame stutter) to **`24`** (41 ms/frame) in `scripts/start_macos_165.sh` after `libnoglass.dylib` dropped `WindowServer` to `7.8%`. (Note: restart `start_macos_165.sh` to apply; higher values like `30` can be tested.)
- **Translator overhead**: `maclator_gemini_v4` uses ~`131%` CPU (multi-thread total) due to no-AVX2 ARM64→x86_64 translation plus `25 ms` `wl_monitor()` backoff on 8 permanently-`POLLIN` `apfelkern` eventfds.
- **Unverified edge cases**: Full reboot regression with `APFELKERN_REFRESH=24` and ad-hoc `codesign -s -` long-term Keychain ACL stability are documented as next checks.

---

## 12. Acknowledgments

- **Maintainer**: [`obhasashare2024-namo`](https://github.com/obhasashare2024-namo)
- **Upstream Projects**: [`m1ga/apfelkern`](https://github.com/m1ga/apfelkern) and [`linuxkid473/maclator`](https://github.com/linuxkid473/maclator) (MIT License, Vihaan Nathan)
- **AI Collaboration**: Root-cause research, code review, and docs co-authored with **Gemini** and **Claude**
