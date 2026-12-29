# 🇯🇵 Linux AVX1 環境で公式 ARM64 版 Google Gemini.app を実行する（`apfelkern` ＋ `maclator`）

**言語切替：** [🇺🇸 English](README.md) | [🇹🇼 繁體中文](README_zh.md) | 🇯🇵 **日本語**

> **実機検証済みベースライン**：
> - **ハードウェア**：ThinkPad Edge E430c — Intel Core i7-3612QM（Ivy Bridge、**AVX1 のみ対応**、AVX2/FMA 非対応）、16 GB RAM ＋ 4 GB zstd `zram0`、Intel HD Graphics 4000（Mesa 25.2.6、OpenGL 4.2 Core）。
> - **ホスト OS**：antiX Linux（`6.6.119-antix.1-amd64-smp` x86_64）。
> - **レイヤー 1（`apfelkern`）**：`ikernel_avx1_cpufamily` により **macOS 26.6.2（Build `25G83`）** x86_64 ユーザーランドを RAM `overlayfs` ＋ 永続バインドマウント（`persist_darwin/`）上で稼働させ、`:27042` 経由で `macos_gtk_view.py` に表示。
> - **レイヤー 2（`maclator`）**：非 AVX2 ビルド `maclator_gemini_v4` を `--no-gpu --sysroot /opt/maclator-sysroot/25G83__Mac14,2` で起動し、公式 ARM64 版 **`Gemini.app`（`1.159.5.1849`）** を実行。
>
> **実測結果**：
> - `WindowServer` CPU：**`99%–115.7%`（`SkyLight` 再帰デッドロック）→ `7.8%–17.8%`（メインスレッド `0.0%`）**
> - `OmahaService` RPC：**`60 秒 (-1001 タイムアウト)` → `< 1.5 秒`**
> - `ListConversationTurns` RPC：**`43.4 秒` → `618.33 ms`**
> - `SecurityAgent` ポップアップゼロ、再起動後の自動ログイン永続化、ログイン後は `Chromium.real` 起動をスキップ（約 `2.5 GB` RAM 節約）、**`Ask Gemini` で `"hi"` 送信 → `"Hi! How can I help you today?"` 応答をスクリーンショット＋OCR で確認済み**。

> **法的表記**：本リポジトリには **Apple や Google のプロプライエタリなバイナリは一切含まれていません**。ネイティブ **Intel x86_64 macOS 15.6（`24G90`）** 向けの手順は姉妹リポジトリ：**[gemini-arm64-macos-x86](https://github.com/obhasashare2024-namo/gemini-arm64-macos-x86)** を参照してください。

---

## 目次
1. [二層アーキテクチャと `25G83__Mac14,2` が必須である理由](#1-二層アーキテクチャと-25g83__mac142-が必須である理由)
2. [6 つの根本原因と修正まとめ](#2-6-つの根本原因と修正まとめ)
3. [手順 1 — Linux ホスト前提設定（antiX / AVX1）](#3-手順-1--linux-ホスト前提設定antix--avx1)
4. [手順 2 — 5 つのパッチ適用と非 AVX2 `maclator` のビルド](#4-手順-2--5-つのパッチ適用と非-avx2-maclator-のビルド)
5. [手順 3 — Universal Shim のビルド（`libnoglass.dylib` & `gai_shim.dylib`）](#5-手順-3--universal-shim-のビルドlibnoglassdylib--gai_shimdylib)
6. [手順 4 — ディレクトリ構成と `persist_darwin/` 永続マウント](#6-手順-4--ディレクトリ構成と-persist_darwin-永続マウント)
7. [手順 5 — Keychain 空パスワード設定と `Info.plist`](#7-手順-5--keychain-空パスワード設定と-infoplist)
8. [手順 6 — macOS `25G83` の起動と Gemini 実行](#8-手順-6--macos-25g83-の起動と-gemini-実行)
9. [Intel HD 4000 GPU ブリッジが不可である理由](#9-intel-hd-4000-gpu-ブリッジが不可である理由)
10. [リリースアセットと SHA256 検証](#10-リリースアセットと-sha256-検証)
11. [チューニングと残るボトルネック](#11-チューニングと残るボトルネック)
12. [謝辞](#12-謝辞)

---

## 1. 二層アーキテクチャと `25G83__Mac14,2` が必須である理由

```text
+----------------------------------------------------------------------+
| Linux ホスト (antiX 6.6.119 x86_64, Ivy Bridge AVX1, 16G RAM+4G zram)|
|   ├─ host_resolver.py (127.0.0.1:18053)  <-- gai_shim 用 TCP DNS     |
|   ├─ host_dns_proxy.py (127.0.0.1:18080) <-- HTTP/CONNECT プロキシ   |
|   ├─ macos_gtk_view.py (:27042)          <-- GTK3 ライブ画面ビューア |
|   └─ ikernel_avx1_cpufamily (--refresh 24, RAM overlayfs + persist)  |
|        └─ ゲスト x86_64: macOS 26.6.2 (25G83, root-intel-2662)       |
|             ├─ WindowServer (ソフトウェア合成, SkyLight 25G83)       |
|             ├─ Chromium.real (非 AVX2、初回 OAuth 時のみ起動)        |
|             └─ maclator_gemini_v4 (--no-gpu --sysroot 25G83__Mac14,2)|
|                  ├─ DYLD_INSERT_LIBRARIES=libnoglass.dylib           |
|                  └─ ゲスト ARM64: Gemini.app (1.159.5.1849)          |
+----------------------------------------------------------------------+
```

`root-intel-2662` の `WindowServer` / `SkyLight` は macOS `26.6.2`（`25G83`）であるため、**`25G83__Mac14,2` の使用が必須**です。macOS `15.6`（`24G90__Mac14,2`）を混在させると `SkyLight`/`Dock` の Mach MIG エラー `-303 MIG_BAD_ID`・`-304 MIG_BAD_ARGUMENTS`（`!cgsConnection`）で停止します。

> **AVX1 と AVX2 における OS バージョン互換性の違い（重要）**
> - **AVX1 のみ対応の CPU**（Ivy Bridge など）：ユーザーランドで安定稼働する macOS バージョンは**ごく限られたバージョンのみ**です（本リポジトリで検証済みなのは `26.6.2` / `25G83` で、`ikernel_avx1_cpufamily`・非 AVX2 版 `maclator`・非 AVX2 版 `Chromium.app` が必須）。
> - **AVX2 対応の x86_64 CPU**（Haswell 以降）：**AVX1 パッチ不要**で**複数の x86_64 macOS バージョン**をユーザー空間でそのまま実行できると見込まれます。AVX2 ホストでの実測・滑らかさの比較は今後 LAN 内で追加検証予定です。

---

## 2. 6 つの根本原因と修正まとめ

| # | 症状 | 根本原因 | 修正内容 |
|---|---|---|---|
| 1 | 黒画面、`trustd` ループ、`SIGILL` 多発、9.6 GB リーク、時刻が 2305 年へ飛ぶ | `ptrace_scope=0` 未設定、`user.idroid.*` xattr 欠落、`ThumbnailsAgent` リーク、AVX2 ブラウザ/Crashpad の `SIGILL`、S3 スリープ復帰の `rdtsc` アンダーフロー | `scripts/start_macos_165.sh` で一括対処 |
| 2 | ゲスト内 DNS タイムアウト | `apfelkern` 内 `mDNSResponder` が外部名前解決に失敗 | `src/gai_shim.c` ＋ `host_resolver.py`（`:18053`）＋ `host_dns_proxy.py`（`:18080`） |
| 3 | macOS 26 で `KERN_NO_SPACE` / `malloc_entropy` クラッシュ | `0x5_4000_0000` が macOS 26 の `libsystem_malloc.dylib` 領域と衝突 | `patches/01-*`, `02-*`（`MACLATOR_FIX_LIBMALLOC=1`） |
| 4 | `OmahaService` 60 秒 `-1001` タイムアウト | `apfelkern` で 8 つの workloop `eventfd` が常時 `POLLIN` となり 8 スロットの `wl_monitor()` が枯渇 | `patches/04-*`, `05-*`（64 スロット化 ＋ `25ms` バックオフ） |
| 5 | 5 分後の Keychain `-60008` と `SecurityAgent` 連続表示 | `darwin` の `login.keychain-db` は**空パスワード `""`**（ホスト root ではない）かつ 300 秒自動ロック | `scripts/start_gemini_and_chromium` で `-p ""` 解錠と `no-timeout`、`persist_darwin/Keychains` 永続化 |
| 6 | 透明ウィンドウと `WindowServer` `99%–115.7%` 張り付き | `25G83` `SkyLight` の無限相互再帰 | `src/noglass_univ.m`（`libnoglass.dylib` v2）＋ `NSConvolutionOverride1/2=0.01`（**`7.8%–17.8%`** へ低下） |

---

## 3. 手順 1 — Linux ホスト前提設定（antiX / AVX1）

1. ホストの S3 スリープを無効化（`rdtsc` リセットによる `commpage.cpp` アンダーフロー防止）。
2. `kernel.yama.ptrace_scope = 0` を設定：
   ```bash
   echo 'kernel.yama.ptrace_scope = 0' | sudo tee /etc/sysctl.d/99-apfelkern-ptrace.conf
   sudo sysctl -p /etc/sysctl.d/99-apfelkern-ptrace.conf
   ```
3. `root-intel-2662` の `user.idroid.*` 拡張属性（xattr）を `rsync -X` や `tar --xattrs` で必ず保持する。
4. AVX2 不要の `Chromium.app`（x86_64）を用意する。
5. 4 GB `zstd` `zram0` を有効化（`scripts/start_macos_165.sh` に組み込み済み）。

---

## 4. 手順 2 — 5 つのパッチ適用と非 AVX2 `maclator` のビルド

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

---

## 5. 手順 3 — Universal Shim のビルド（`libnoglass.dylib` & `gai_shim.dylib`）

```bash
cd /path/to/gemini-arm64-apfelkern-avx1
chmod +x scripts/build_shims.sh
./scripts/build_shims.sh
```

> **注意**：`CASDFLayer` に `setHidden:YES` を適用すると `25G83` では `OmnichatWindow` の中身ごと消えるため、必ず本リポジトリの v2 版を使用してください。

---

## 6. 手順 4 — ディレクトリ構成と `persist_darwin/` 永続マウント

`APFELKERN_BASE`（既定 `/mnt/512evo850V/ikernel_maclator`）と `APFELKERN_DISK_LABEL`（既定 `512evo850V`）で配置先を変更できます。USB の再列挙（`/dev/sdc1` → `/dev/sdd1`）が起きてもラベル指定 `mount -L` により自動復旧します。

---

## 7. 手順 5 — Keychain 空パスワード設定と `Info.plist`

- `login.keychain-db` は**空パスワード `""`**（ホストの root パスワードではありません）。
- バイナリを再ビルドして古い `"Gemini Safe Storage"` の ACL と不整合が起きた場合のみ、バックアップ後にゲスト Terminal で一度削除します：
  ```sh
  security delete-generic-password -s "Gemini Safe Storage" ~/Library/Keychains/login.keychain-db
  ```
- `scripts/Info.plist`（`CFBundleExecutable=maclator_gemini_v4` と `googlegemini`/`comgooglegemini` 定義済み）を配置します。

---

## 8. 手順 6 — macOS `25G83` の起動と Gemini 実行

Linux ホスト側：
```bash
APFELKERN_REFRESH=24 bash scripts/start_macos_165.sh
python3 -u scripts/macos_gtk_view.py 27042
```

macOS ゲスト Terminal 側：
```sh
# 初回ログイン（Chromium.real を同時起動）
/opt/start_gemini_and_chromium --with-chromium

# 2 回目以降（Data/user* が存在すれば Chromium を自動スキップ）
/opt/start_gemini_and_chromium
```

---

## 9. Intel HD 4000 GPU ブリッジが不可である理由

キャプチャした `SkyLight` スタックトレースと各 GPU パスの比較は **[docs/GPU_BRIDGE_ANALYSIS.md](docs/GPU_BRIDGE_ANALYSIS.md)** を参照してください。

---

## 10. リリースアセットと SHA256 検証

**[Releases `v1.0.0`](https://github.com/obhasashare2024-namo/gemini-arm64-apfelkern-avx1/releases/tag/v1.0.0)** にビルド済み Universal dylib・全 5 パッチ・スクリプト一式を添付しています：
- `libnoglass.dylib`（`4f6ae50e276375cdd24645eb183f1a7bed75185c87ae2383e339f5a574ab455e`）
- `gai_shim.dylib`（`43c8d21082a688947f6c4858cde84a0aff4047250fe9be639bd74f2466c2037d`）
- `01-loader-main-base-libmalloc.patch` .. `05-workq-wl-monitor-64event-apfelkern.patch`
- `gemini-arm64-apfelkern-avx1-suite.zip`
- `SHA256SUMS.txt`

```bash
sha256sum -c SHA256SUMS.txt
```

---

## 11. チューニングと残るボトルネック

- リフレッシュレートは `WindowServer` 負荷解消に伴い `10` → **`24` Hz** へ引き上げ済み（`start_macos_165.sh` 再起動で反映）。
- 非 AVX2 の ARM64→x86_64 変換と常時 `POLLIN` の `eventfd` ポーリングにより、`maclator_gemini_v4` 本体のマルチスレッド合計は引き続き約 `131%` CPU を消費します。

---

## 12. 謝辞

- **メンテナ**：[`obhasashare2024-namo`](https://github.com/obhasashare2024-namo)
- **上流プロジェクト**：[`m1ga/apfelkern`](https://github.com/m1ga/apfelkern) / [`linuxkid473/maclator`](https://github.com/linuxkid473/maclator)（MIT ライセンス、Vihaan Nathan）
- **AI 協調調査・監査**：**Gemini** および **Claude**
