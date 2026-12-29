# GPU Bridge Feasibility & `SkyLight` Stack Trace Analysis

> Tested on ThinkPad Edge E430c (`i7-3612QM`, Ivy Bridge AVX1-only, Intel HD Graphics 4000, Mesa 25.2.6, antiX Linux kernel `6.6.119-antix.1-amd64-smp`).

## 1. Captured `WindowServer` Infinite Recursion Traces (25G83, `--no-gpu`)
When `Gemini` opened `OmnichatWindow` (`FullViewState`) without `libnoglass.dylib`, `WindowServer` pinned one CPU thread at `99%` (`113%–115.7%` total process CPU), panel link `:27042` emitted `0–1` frame in `2.5–5s`, the guest menu bar clock froze, and mouse/keyboard events stalled completely.

### Trace A — Default `Info.plist` (`reduceTransparency=true`, `reduceMotion=true`, `--refresh 10`)
```text
ikernel: thread 21363 (/System/Library/PrivateFrameworks/SkyLight.framework/Resources/WindowServer pid 71):
  running pc 0x7ff80d5fc2a7 rax 0x5001a914c rdi 0xfffffef0 rsi 0x22 rdx 0x16ffe6170
  frame  0 0x7ff80d5fc89c
  frame  1 0x7ff80d6b2345
  frame  2 0x7ff80d665ee0
  frame  3 0x7ff80d66e0d8
  frame  4 0x7ff80d57de26
  frame  5 0x7ff80d56d5dd
  frame  6 0x7ff80d572b3a
  frame  7 0x7ff80d74300f
  frame  8 0x7ff80d73ba9c
  frame  9 0x7ff80d606ab7
  frame 10 0x7ff80d73dc27
  frame 11 0x7ff80d606ab7
  frame 12 0x7ff80d73dc27
  ... (repeats indefinitely)
```

### Trace B — With `UIDesignRequiresCompatibility = YES`
```text
ikernel: thread 7938 (/System/Library/PrivateFrameworks/SkyLight.framework/Resources/WindowServer pid 71):
  running pc 0x7ff80d5fc2a7 rax 0x5001a0ca4 rdi 0xfffffe48 rsi 0x5 rdx 0x170852df0
  frame  0 0x7ff80d5fb9a5
  frame  1 0x7ff80d6b2345
  frame  2 0x7ff80d665ee0
  frame  3 0x7ff80d66e0d8
  frame  4 0x7ff80d57de26
  frame  5 0x7ff80d56d5dd
  frame  6 0x7ff80d56cb18
  frame  7 0x7ff80d56ea89
  frame  8 0x7ff80d56d5dd
  frame  9 0x7ff80d56cb18
  frame 10 0x7ff80d56ea89
  ... (repeats indefinitely)
```

## 2. Why `libnoglass.dylib` Fixed It (Measured Comparison)

| Configuration | `WindowServer` CPU | Main Thread | Panel Output | `Ask Gemini` Input |
|---|---:|---:|---|---|
| Baseline (`25G83`, `--no-gpu`, `--refresh 20`) | `87.2%–115.7%` | `98%` (stuck) | `0` frames / 3s | Frozen |
| + `reduceMotion=true`, `--refresh 10` | `99.0%` | `99%` (stuck) | `1` frame / 2.5s | Frozen |
| + `UIDesignRequiresCompatibility=YES` | `99.0%` | `99%` (stuck) | `1` frame / 2.5s | Frozen |
| + `libnoglass.dylib` v1 (with `CASDFLayer` hidden) | `10.0%–11.0%` | `0.0%` | Responsive | Window interior hidden |
| + **`libnoglass.dylib` v2** (no `CASDFLayer` hide + solid bg) | **`7.8%–17.8%`** | **`0.0%`** | Smooth & responsive | **`"hi"` -> `Hi! How can I help you today?`** |

> Note: `ListConversationTurns` RPC latency also dropped from `43.4 s` (under `WindowServer` lockup/starvation) to **`618.33 ms`**.

## 3. Why GPU Bridging on Intel HD 4000 Is Not Viable

| Path | Verdict | Technical Reason |
|---|---|---|
| `maclator --gpu` (`libmclbridge.dylib` / `libmclmetal.dylib`) | **Not viable** | Bridges guest ARM64 Metal calls to the *host OS inside maclator* — which here is `apfelkern`'s x86_64 macOS userland with **no `IOAccelerator` / Metal device**. Also does not accelerate `WindowServer`, and upstream `maclator` states `CAMetalLayer` / heavy Swift apps are unbridged. |
| `apfelkern --gpu` + Intel HD 4000 Vulkan (`hasvk`) | **Not viable** | Mesa `hasvk` on Ivy Bridge reports incomplete/non-conformant Vulkan (`conformanceVersion = 0.0.0.0`). `metal2vulkan`-style backends require `shaderInt64` and ~196K bindless descriptors that HD 4000 cannot satisfy. |
| `apfelkern --gpu` + Intel HD 4000 OpenGL (`crocus`) | **Not viable for Metal** | `crocus` caps at OpenGL 4.2 Core — missing OpenGL 4.3 Compute Shaders & full SSBO pipeline required for QuartzCore/Metal glass shaders. |
| `apfelkern --gpu` + `lavapipe` (CPU Vulkan) | **Future experiment** | Conformant Vulkan, but on AVX1-only i7-3612QM LLVMpipe competes heavily with `maclator` and requires building an x86_64 `gpu_host` + guest bundle (no `gpu_host` binary is shipped in standard setups). |
| **Discrete NVIDIA GT 635M** | **Blocked on E430c** | Enabling the proprietary driver on this ThinkPad E430c breaks host networking. |

## 4. Remaining Bottleneck & Tuning
With `WindowServer` fixed at `7.8%–17.8%`, remaining latency comes from:
1. **`--refresh 10`** (100 ms frame cap) — raised to **`--refresh 24`** (41 ms) in `scripts/start_macos_165.sh` via `APFELKERN_REFRESH=24`.
2. **`maclator_gemini_v4` CPU (`~131%` single-core equivalent)** — baseline cost of software ARM64→x86_64 translation without AVX2 plus `25ms` `wl_monitor()` backoff polling on 8 permanently-`POLLIN` `apfelkern` eventfds.
