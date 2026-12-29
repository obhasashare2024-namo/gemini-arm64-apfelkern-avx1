# Changelog

All notable changes to this project will be documented in this file.

## [v1.0.0] - 2026-12-29

### Added
- Trilingual step-by-step documentation (`README.md`, `README_zh.md`, `README_ja.md`) covering the dual-layer `apfelkern` (macOS 26.6.2 `25G83`) + `maclator` (no-AVX2) stack on Ivy Bridge AVX1 Linux.
- Universal (`x86_64 + arm64`) `src/noglass_univ.m` breaking the `25G83` `SkyLight` infinite recursion (`WindowServer` CPU reduced from `99%–115.7%` to `8%–17.8%`, main thread `0.0%`).
- Universal (`x86_64 + arm64`) `src/gai_shim.c` (`DYLD_INTERPOSE`) + `scripts/host_resolver.py` (`127.0.0.1:18053`) + `scripts/host_dns_proxy.py` (`127.0.0.1:18080`) bypassing `mDNSResponder` timeouts.
- Full `maclator` patch set: `01-loader-main-base-libmalloc.patch`, `02-syscalls-libmalloc-apfelkern.patch`, `03-aot-safety.patch`, `04-workq-manager-kq-isolation.patch`, `05-workq-wl-monitor-64event-apfelkern.patch`.
- Operational scripts: `scripts/start_macos_165.sh` (env-configurable, `--refresh 24` default, `persist_darwin` bind-mounts), `scripts/start_gemini_and_chromium` (empty-password Keychain unlock, `defaults` baseline, `libnoglass.dylib` injection, skips Chromium once logged in), `scripts/macos_gtk_view.py`, `scripts/grab.py`, `scripts/input.py`, `scripts/build_shims.sh`, and `scripts/Info.plist`.
- `docs/GPU_BRIDGE_ANALYSIS.md` documenting why `maclator --gpu` and Intel HD 4000 (`hasvk` / `crocus`) are not viable on this stack alongside captured `SkyLight` stack traces.
