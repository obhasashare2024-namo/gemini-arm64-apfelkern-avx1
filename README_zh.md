# 🇹🇼 在 Linux AVX1 老機上運行官方 ARM64 版 Google Gemini.app（`apfelkern` ＋ `maclator`）

**語言切換：** [🇺🇸 English](README.md) | 🇹🇼 **繁體中文** | [🇯🇵 日本語](README_ja.md)

> **實機驗證基線**：
> - **硬體**：ThinkPad Edge E430c — Intel Core i7-3612QM（Ivy Bridge，**僅支援 AVX1**，無 AVX2/FMA）、16 GB RAM ＋ 4 GB zstd `zram0`、內顯 Intel HD Graphics 4000（Mesa 25.2.6，OpenGL 4.2 Core）。
> - **宿主系統**：antiX Linux（`6.6.119-antix.1-amd64-smp` x86_64）。
> - **第一層（`apfelkern`）**：`ikernel_avx1_cpufamily`，以 RAM `overlayfs` ＋ `persist_darwin/` 掛載運行 **macOS 26.6.2（Build `25G83`）** x86_64 用戶態，經 `:27042` 串流至 `macos_gtk_view.py`。
> - **第二層（`maclator`）**：無 AVX2 版 `maclator_gemini_v4`，以 `--no-gpu --sysroot /opt/maclator-sysroot/25G83__Mac14,2` 運行官方 ARM64 **`Gemini.app`（`1.159.5.1849`）**。
>
> **實測改善數據**：
> - `WindowServer` CPU：**`99%–115.7%`（`SkyLight` 遞迴死鎖）→ `7.8%–17.8%`（主執行緒 `0.0%`）**
> - `OmahaService` RPC：**`60 秒 (-1001 逾時)` → `< 1.5 秒`**
> - `ListConversationTurns` RPC：**`43.4 秒` → `618.33 ms`**
> - 零 `SecurityAgent` 彈窗、跨重啟自動登入持久化、登入後自動跳過 `Chromium.real`（省下約 `2.5 GB` RAM）、**`Ask Gemini` 輸入 `"hi"` → 取得 Neon 回覆 `"Hi! How can I help you today?"`**（截圖與 OCR 雙重確認）。

> **法律聲明**：本倉庫**不包含任何 Apple 或 Google 專有二進制檔案**（不含 macOS rootfs、`dyld_shared_cache`、`Chromium.app`、`Gemini.app`）。請自行從官方來源取得。若為**原生 Intel x86_64 macOS 15.6（`24G90`）**，請改用姊妹倉庫：**[gemini-arm64-macos-x86](https://github.com/obhasashare2024-namo/gemini-arm64-macos-x86)**。

---

## 目錄
1. [雙層架構與為何必須使用 `25G83__Mac14,2`](#1-雙層架構與為何必須使用-25g83__mac142)
2. [六大根因與修復總表](#2-六大根因與修復總表)
3. [步驟 1 — 宿主 Linux 前置設定（antiX / AVX1）](#3-步驟-1--宿主-linux-前置設定antix--avx1)
4. [步驟 2 — 套用 5 份補丁並編譯無 AVX2 版 `maclator`](#4-步驟-2--套用-5-份補丁並編譯無-avx2-版-maclator)
5. [步驟 3 — 編譯 Universal Shim（`libnoglass.dylib` 與 `gai_shim.dylib`）](#5-步驟-3--編譯-universal-shimlibnoglassdylib-與-gai_shimdylib)
6. [步驟 4 — 目錄佈局與 `persist_darwin/` 持久化掛載](#6-步驟-4--目錄佈局與-persist_darwin-持久化掛載)
7. [步驟 5 — Keychain 空密碼設定與 `Info.plist`](#7-步驟-5--keychain-空密碼設定與-infoplist)
8. [步驟 6 — 啟動 macOS `25G83` 並執行 Gemini](#8-步驟-6--啟動-macos-25g83-並執行-gemini)
9. [為何無法橋接 Intel HD 4000 核顯](#9-為何無法橋接-intel-hd-4000-核顯)
10. [Release 附件與 SHA256 校驗](#10-release-附件與-sha256-校驗)
11. [流暢度調優與殘餘瓶頸](#11-流暢度調優與殘餘瓶頸)
12. [致謝](#12-致謝)

---

## 1. 雙層架構與為何必須使用 `25G83__Mac14,2`

```text
+----------------------------------------------------------------------+
| Linux 宿主 (antiX 6.6.119 x86_64, Ivy Bridge AVX1, 16G RAM + 4G zram)|
|   ├─ host_resolver.py (127.0.0.1:18053)  <-- gai_shim TCP DNS 解析   |
|   ├─ host_dns_proxy.py (127.0.0.1:18080) <-- HTTP/CONNECT 代理       |
|   ├─ macos_gtk_view.py (:27042)          <-- GTK3 即時畫面視窗       |
|   └─ ikernel_avx1_cpufamily (--refresh 24, RAM overlayfs + persist)  |
|        └─ 客體 x86_64: macOS 26.6.2 (25G83, root-intel-2662)         |
|             ├─ WindowServer (純軟體合成, SkyLight 25G83)             |
|             ├─ Chromium.real (無 AVX2 版，僅初次 OAuth 登入啟動)     |
|             └─ maclator_gemini_v4 (--no-gpu --sysroot 25G83__Mac14,2)|
|                  ├─ DYLD_INSERT_LIBRARIES=libnoglass.dylib           |
|                  └─ 客體 ARM64: Gemini.app (1.159.5.1849)            |
+----------------------------------------------------------------------+
```

**不可妥協之鐵則**：因 `root-intel-2662` 內部的 `WindowServer` / `SkyLight` 為 macOS `26.6.2`（`25G83`），**必須搭配 `25G83__Mac14,2`**。若混用 macOS `15.6`（`24G90__Mac14,2`），會立刻觸發 `SkyLight` / `Dock` Mach MIG 錯誤 `-303 MIG_BAD_ID` 與 `-304 MIG_BAD_ARGUMENTS`（`!cgsConnection`）而卡死。

> **AVX1 與 AVX2 之 OS 版本相容性差異（重要說明）**
> - **僅支援 AVX1 之舊世代 CPU**（如 Ivy Bridge）：僅有**極少數特定版本的 macOS 用戶態**能成功開機並穩定運行（本倉庫實測驗證為 `26.6.2` / `25G83`，且必須搭配 `ikernel_avx1_cpufamily`、無 AVX2 版 `maclator` 與無 AVX2 版 `Chromium.app`）。
> - **支援 AVX2 之 x86_64 CPU**（Haswell 以上）：預期可於用戶態**免套用 AVX1 補丁**直接跑通**多種 x86_64 macOS 版本**（使用原版 `apfelkern` 與標準 `maclator` 編譯產物即可）。後續將在局域網進一步實測 AVX2 宿主之流暢度與幀率表現。

---

## 2. 六大根因與修復總表

| # | 異常現象 | 根本原因 | 本倉庫對應修復 |
|---|---|---|---|
| 1 | 黑屏、`trustd` 死迴圈、`SIGILL` 進程風暴、9.6 GB 洩漏、時鐘跳至 2305 年 | 缺 `ptrace_scope=0`、遺失 `user.idroid.*` xattr、`ThumbnailsAgent` 洩漏、AVX2 版瀏覽器/Crashpad `SIGILL`、宿主 S3 休眠重置 `rdtsc` 使 `commpage.cpp` 無符號下溢 | `scripts/start_macos_165.sh`（停用休眠、stub `ThumbnailsAgent` 與 `chrome_crashpad_handler`、保留 xattr、設定 `ptrace_scope=0`） |
| 2 | 客體內 `mDNSResponder` / `dig` DNS 逾時 | `apfelkern` 客體內建 DNS 無法解析外網域名 | `src/gai_shim.c`（`DYLD_INTERPOSE` 攔截 `getaddrinfo`/`freeaddrinfo`）＋ `host_resolver.py`（`:18053`）＋ `host_dns_proxy.py`（`:18080`） |
| 3 | macOS 26 `KERN_NO_SPACE` / `malloc_entropy` 崩潰 | 預設位址 `0x5_4000_0000` 撞上 macOS 26 `libsystem_malloc.dylib` 保留區 | `patches/01-loader-main-base-libmalloc.patch` 與 `02-syscalls-libmalloc-apfelkern.patch`（`MACLATOR_FIX_LIBMALLOC=1`） |
| 4 | `OmahaService` `-1001` 60 秒逾時、OAuth 後 RPC 全部卡住 | `apfelkern` 有 8 個 workloop `eventfd` 長亮 `POLLIN`，餓死 `wl_monitor()` 的 8 格緩衝（35 秒內空轉 `113,984` 次） | `patches/04-workq-manager-kq-isolation.patch` 與 `05-workq-wl-monitor-64event-apfelkern.patch`（擴容至 64 格＋`25ms` 退避） |
| 5 | 5 分鐘後 Keychain `-60008`、`SecurityAgent` 反覆彈窗 | `darwin` 的 `login.keychain-db` 密碼為**空字串 `""`**（非宿主 root 密碼），預設 300s 上鎖；且未簽章執行檔 hash 改變會破壞 ACL | `scripts/start_gemini_and_chromium` 自動以 `-p ""` 解鎖並設 `no-timeout`，搭配 `persist_darwin/Keychains` bind-mount |
| 6 | `OmnichatWindow` 全透明、`WindowServer` 鎖死 `99%–115.7%` CPU（2.5s 僅 0–1 幀） | `25G83` `SkyLight` 於 `--no-gpu` 陷入無限互相遞迴（見 `docs/GPU_BRIDGE_ANALYSIS.md` 實測堆疊） | `src/noglass_univ.m`（`libnoglass.dylib`）＋ `reduceTransparency`/`reduceMotion` ＋ `NSConvolutionOverride1/2=0.01`（CPU 驟降至 **`7.8%–17.8%`**） |

---

## 3. 步驟 1 — 宿主 Linux 前置設定（antiX / AVX1）

1. **永久停用宿主 S3 休眠**（防止 `rdtsc` 歸零導致 `commpage.cpp` 下溢至 2305 年崩潰）。
2. **開啟 `ptrace_scope=0`**（供 `ikernel` `mig.cpp` 使用 `process_vm_readv`）：
   ```bash
   echo 'kernel.yama.ptrace_scope = 0' | sudo tee /etc/sysctl.d/99-apfelkern-ptrace.conf
   sudo sysctl -p /etc/sysctl.d/99-apfelkern-ptrace.conf
   ```
3. **完整保留 `root-intel-2662` 之 `user.idroid.*` 擴充屬性（xattr）**：搬移時務必使用 `rsync -X` 或 `tar --xattrs`（遺失會讓 `trustd` 陷入 `EACCES -> O_RDONLY -> fcntl(0x5d) EBADF` 死迴圈）。
4. **準備無 AVX2 之 `Chromium.app`**（Ivy Bridge 上執行 AVX2 瀏覽器會直接 `SIGILL rc=132`）。
5. **配置 4 GB `zstd` `zram0`**（`scripts/start_macos_165.sh` 已內建自動配置）。

---

## 4. 步驟 2 — 套用 5 份補丁並編譯無 AVX2 版 `maclator`

於 x86_64 macOS 編譯（切勿在 AVX2 機器加 `-C target-cpu=native`，以免無法於 Ivy Bridge 執行）：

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

> **位址提醒**：小型測試 App（如 `MaclatorCalc`）可用 `MACLATOR_MAIN_BASE=0x180000000`；官方 `Gemini.app`（`1.159.5.1849`）搭配 `MACLATOR_FIX_LIBMALLOC=1` 於 `scripts/start_gemini_and_chromium` 使用 `0x540000000`。

---

## 5. 步驟 3 — 編譯 Universal Shim（`libnoglass.dylib` 與 `gai_shim.dylib`）

於 macOS 編譯：
```bash
cd /path/to/gemini-arm64-apfelkern-avx1
chmod +x scripts/build_shims.sh
./scripts/build_shims.sh
```

亦可直接從 **[Releases `v1.0.0`](https://github.com/obhasashare2024-namo/gemini-arm64-apfelkern-avx1/releases/tag/v1.0.0)** 下載已編譯好的 Universal dylib。

`src/noglass_univ.m` 攔截清單（僅在 `#ifdef __aarch64__` 啟用）：
- `-[NSWindow setHasShadow:]` → 強制 `NO`
- `-[NSWindow setOpaque:]` → 強制 `YES`
- `-[NSWindow setBackgroundColor:]` → 強制 `[NSColor windowBackgroundColor]`（實心背景）
- `-[NSThemeFrame _cornerMask]` → 回傳 `nil`
- `-[CABackdropLayer setEnabled:]` → 強制 `NO`
- `-[CABackdropLayer setFilters:]` → 強制 `nil`
- `-[CALayer addAnimation:forKey:]` → 空函式（消除連續重繪）

> **踩坑警示**：**嚴禁**將 `CASDFLayer` 設為 `hidden = YES`——在 `25G83` 下這會把整個 `OmnichatWindow` 內部內容一併隱藏！請使用本倉庫 v2 版實作。

---

## 6. 步驟 4 — 目錄佈局與 `persist_darwin/` 持久化掛載

建議放在外置 USB SSD（預設磁碟標籤 `512evo850V`，可用環境變數 `APFELKERN_BASE` / `APFELKERN_DISK_LABEL` 覆寫；腳本以 `mount -L` 掛載，不怕 USB 重枚舉從 `/dev/sdc1` 變 `/dev/sdd1`）：

```text
/mnt/512evo850V/ikernel_maclator/
├── ikernel_avx1_cpufamily
├── root-intel-2662/                    # macOS 26.6.2 (25G83) rootfs（保留 user.idroid.* xattrs）
├── maclator/
│   ├── bin/
│   │   ├── maclator_gemini_v4
│   │   ├── libnoglass.dylib
│   │   ├── gai_shim.dylib
│   │   ├── host_resolver.py
│   │   └── host_dns_proxy.py
│   └── apps/
│       ├── Gemini.app/                 # 官方 ARM64 Gemini.app (1.159.5.1849)
│       ├── Gemini (ARM64).app/         # 包裝殼（Info.plist + maclator_gemini_v4）
│       └── Chromium.app/               # 無 AVX2 x86_64 Chromium
├── maclator-sysroot/
│   └── 25G83__Mac14,2/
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

---

## 7. 步驟 5 — Keychain 空密碼設定與 `Info.plist`

- **密碼**：`apfelkern` 客體 `darwin` 帳號的 `login.keychain-db` 預設為**空密碼 `""`**（**不是**宿主 Linux root 密碼）。
- **防上鎖**：`scripts/start_gemini_and_chromium` 會自動執行：
  ```sh
  security unlock-keychain -p "" ~/Library/Keychains/login.keychain-db
  security set-keychain-settings ~/Library/Keychains/login.keychain-db
  ```
- **重編譯後清除舊 ACL（一次性）**：若先前舊版未簽章 `maclator_gemini_v4` 已建立 `"Gemini Safe Storage"`，替換新執行檔會造成 `SecurityAgent` 反覆彈窗且 `Always Allow` 失效。先備份 `persist_darwin/Keychains`，再於客體 Terminal 執行一次：
  ```sh
  security delete-generic-password -s "Gemini Safe Storage" ~/Library/Keychains/login.keychain-db
  ```
- **`Info.plist`**：將 `scripts/Info.plist` 放入 `Gemini (ARM64).app/Contents/Info.plist`（含 `CFBundleExecutable=maclator_gemini_v4` 與 `googlegemini` / `comgooglegemini`）。

---

## 8. 步驟 6 — 啟動 macOS `25G83` 並執行 Gemini

Linux 宿主端：
```bash
# 可透過 APFELKERN_REFRESH 調整幀率（預設 24 Hz）
APFELKERN_REFRESH=24 bash scripts/start_macos_165.sh

# 另一終端開啟即時 GTK3 畫面視窗
python3 -u scripts/macos_gtk_view.py 27042
```

macOS 客體 Terminal 端：
```sh
# 首次 OAuth 登入（同時啟動 Chromium.real）：
/opt/start_gemini_and_chromium --with-chromium

# 已完成登入後（偵測到 Data/user* 自動跳過 Chromium.real，省約 2.5 GB RAM）：
/opt/start_gemini_and_chromium
```

從宿主驗證 `WindowServer` 負載：
```bash
WS_PID=$(pgrep -n WindowServer)
top -H -b -n 2 -d 1 -p "$WS_PID" | grep -A 5 "PID USER" | tail -n 6
```
預期：`WindowServer` 降至 `8%–18%`（主執行緒 `0.0%`），`Ask Gemini` 可直接打字送出並即時獲得回覆。

---

## 9. 為何無法橋接 Intel HD 4000 核顯

完整 `SkyLight` 遞迴堆疊與五條路徑對比表（`maclator --gpu`、`hasvk`、`crocus`、`lavapipe`、GT 635M）請見 **[docs/GPU_BRIDGE_ANALYSIS.md](docs/GPU_BRIDGE_ANALYSIS.md)**。

---

## 10. Release 附件與 SHA256 校驗

預編譯 Universal dylib、全 5 份補丁與腳本打包檔已上傳至 **[Releases `v1.0.0`](https://github.com/obhasashare2024-namo/gemini-arm64-apfelkern-avx1/releases/tag/v1.0.0)**：
- `libnoglass.dylib`（`4f6ae50e276375cdd24645eb183f1a7bed75185c87ae2383e339f5a574ab455e`）
- `gai_shim.dylib`（`43c8d21082a688947f6c4858cde84a0aff4047250fe9be639bd74f2466c2037d`）
- `01-loader-main-base-libmalloc.patch` .. `05-workq-wl-monitor-64event-apfelkern.patch`
- `gemini-arm64-apfelkern-avx1-suite.zip`
- `SHA256SUMS.txt`

```bash
sha256sum -c SHA256SUMS.txt
```

---

## 11. 流暢度調優與殘餘瓶頸

- **刷新率（`APFELKERN_REFRESH`）**：已由 `10`（100 ms/幀頓挫）調升為 **`24`**（41 ms/幀），需重啟 `start_macos_165.sh` 生效。
- **轉譯器本體開銷**：無 AVX2 的 ARM64→x86_64 軟體轉譯加上 8 個常亮 `eventfd` 的 `25ms` 退避輪詢，使 `maclator_gemini_v4` 多核合計佔用約 `131%` CPU。

---

## 12. 致謝

- **專案維護者**：[`obhasashare2024-namo`](https://github.com/obhasashare2024-namo)
- **上游專案**：[`m1ga/apfelkern`](https://github.com/m1ga/apfelkern) 與 [`linuxkid473/maclator`](https://github.com/linuxkid473/maclator)（MIT 授權，Vihaan Nathan）
- **AI 協同研究與審計**：**Gemini** 與 **Claude**
