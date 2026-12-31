# video_sniffing

[![CI](https://github.com/0377/SniffVault/actions/workflows/ci.yml/badge.svg)](https://github.com/0377/SniffVault/actions/workflows/ci.yml)

开源个人离线视频库：在应用内解析/嗅探视频资源，缓存到本地播放。支持 Android、iOS、Windows、macOS、Android TV（自编译安装）。

## 0.2.2

本版包含 0.2.1 的功能更新，并修复 Android 发布构建。Android 工程使用 Gradle 9.5.0、Android Gradle Plugin 9.3.1 和 Kotlin 2.4.20，与 Flutter 3.50.4 模板一致。请使用 JDK 21 运行 Gradle 和发布版 Lint 检查，应用的 Java 编译目标仍为 17。

本版升级会在首次打开片库时为同名同季的重复剧集添加「（副本 N）」后缀，未填季数也适用。保留所有分集、文件、海报和进度。升级前建议备份应用数据目录。重命名不会覆盖已有同名同季剧集，确认需要后可在详情页手动合并副本。

新下载文件名包含任务 ID，已有缓存不搬移。删除条目、分集和合并清理时保留其他记录仍使用的文件。更换下载地址仅限 HTTP(S)，协议、主机或有效端口改变后不会复用原 Cookie 和 Referer。如需重新登录，请从内置浏览器重新入队。

内置浏览器会检查主页面和同源 iframe 中已有的视频，并持续监听新播放器、切换清晰度时的换源和嵌套框架加载。需要点击播放的页面，请先启动播放器再查看「嗅探候选」。浏览器禁止访问的跨域框架不会被扫描。

Rust 调用方使用 Engine 写入领域数据。存储和下载内部测试已移到 engine/tests/internal，通过 cargo test --manifest-path engine/Cargo.toml --lib 执行。详见[规格](docs/superpowers/specs/2026-12-31-stability-design.md)和[实施计划](docs/superpowers/plans/2026-12-31-stability.md)。

### 功能修复

- Windows 切换栏目和打开下载确认页时隐藏原生网页。地址栏编辑后先点「打开」，加载完成后再点「解析本页」。
- HLS 清晰度与具体下载地址绑定。单码率资源可以直接下载，加载失败可重试。剧集列表优先使用网页标题，缺少标题时请填写剧名。
- 页面 Cookie 和 Referer 仅用于同源请求，跨域媒体及重定向不携带原页面凭据。投送时过滤含网址或鉴权信息的历史标题。
- 下载完成或失败后自动更新任务，完成时同步刷新片库。保存设置后，新启动的下载使用最新配置，运行中的下载保留原配置。修改媒体目录不会搬移旧文件，目录外的文件无法投送。
- 播放暂停、进入后台和返回时按播放器实际位置保存续播进度。

### 下载与恢复

网页和 HLS 清单重定向后，按最终地址解析相对链接。每次下载只读取一次选中的媒体清单，恢复时补齐缺失分片，再按播放顺序合并。清单中的分片信息发生变化时会重新下载，避免混入旧内容。

MP4 和 WebM 直链无需服务器支持 HEAD。断点续传时校验返回的字节范围，服务器忽略或拒绝旧范围时可从头下载。下载过程中持续收到数据的长视频不受 30 秒总时长限制。

## 影院界面

应用固定使用效果图的深色主题，不随系统明暗切换。片库支持本地片名搜索，默认最近添加优先，可按名称或最近观看排序，桌面可切换海报和列表。宽屏侧栏显示数据卷用量，手机保留五个入口。观看记录仅保存在本机。旧记录保留位置，继续播放后补记观看时间和实际时长。Flutter 与 Rust 需一起重新构建。参考[界面规格](docs/superpowers/specs/2026-12-31-cinema.md)、[验收计划](docs/superpowers/plans/2026-12-31-cinema.md)和[运行截图与测试记录](assets/mockups/verification/README.md)。

## 使用责任

本工具仅供用户缓存其有权离线使用的内容。请遵守当地法律法规与内容提供方条款。项目不提供任何侵权片源导航。

## 仓库结构

- `engine/` — Rust 核心（片库、任务、下载、解析、LAN）
- `app/` — Flutter UI（片库、浏览、任务、添加、播放器；Riverpod + go_router + media_kit）
- `platforms/` — 原生胶水（`webview_sniff`：Cookie 仓 + Android `isTelevision`；`share_ingress`：iOS Share Extension 源文件托管）

## 持续集成

合并到 `main` 前须通过 GitHub Actions：**fmt**（ubuntu）、**test + clippy**（Linux / macOS / Windows 三平台）、**flutter-test**（macOS / Windows 单元测试）、**flutter-integration**（macOS 引擎 FFI、UI、深链 U8、投送 U10、浏览 U6、片库删除 U11、片库合并 U11b、片库海报 U11c 与设置/失败重试 U11d 集成冒烟，并行 job）。

macOS 无头 CI 验证下载入库和写入进度后重开的续播入口。Windows CI 在单元测试后运行完整 U1–U3，使用真实播放器检查暂停、返回和重开后的播放位置。

共用 CI 的 `build-android` 按三种 ABI 构建 Release APK，逐包检查原生引擎和 FFmpeg。只有发版标签触发的构建会上传 APK 供发布使用。

本地可运行与 CI 相同检查：

```bash
cargo fmt --manifest-path engine/Cargo.toml --all -- --check
cargo test --manifest-path engine/Cargo.toml --workspace
cargo clippy --manifest-path engine/Cargo.toml --all-targets --all-features -- -D warnings
cd app && flutter pub get && flutter test
```

发版复用上述完整 CI。推送 `v*` tag（如 `v0.1.0`）触发 Release workflow（`.github/workflows/release.yml`），质量检查通过后自动创建 GitHub Release。

## 构建引擎

```bash
cd engine && cargo test --workspace
```

解析与嗅探（Plan 3）：`Engine::resolve_url`、`resolve_qualities`、`sniff_urls`。

## Flutter + FFI

`app/` 通过 Cargokit（`rust_lib_video_sniffing`）在构建时编译 `engine/ffi`；Windows 和 Android 直接定位 `engine/ffi`，无需 Git 符号链接。Apple 构建仍需保留 `app/rust_builder/rust` 链接。

前置：安装 [Flutter](https://docs.flutter.dev/get-started/install) stable，macOS 桌面需启用 desktop 支持。

```bash
# 引擎 workspace（含 ffi crate）
cargo test --manifest-path engine/Cargo.toml --workspace

# macOS 桌面构建与测试
flutter config --enable-macos-desktop
cd app
flutter pub get
flutter test
flutter build macos --debug

# FFI 集成冒烟（需 macOS 设备；CI 在独立 job 中各跑一次）
flutter test integration_test/engine_smoke_test.dart -d macos
flutter test integration_test/ui_test.dart -d macos --dart-define=INTEGRATION_SKIP_PLAYER=true
flutter test integration_test/deep_link_test.dart -d macos
flutter test integration_test/cast_test.dart -d macos
# 完整 UI 流程（含播放器，Windows CI 或本地有 GUI 时）
flutter test integration_test/ui_test.dart -d windows
# 在有 GUI 的 Mac 上使用 flutter test integration_test/ui_test.dart -d macos

# 浏览 U6 门禁（本地交付必须通过，不要 skip）
flutter test integration_test/browse_test.dart -d macos
# 仅调试时跳过浏览 WebView（CI 默认跑 browse suite）
# flutter test integration_test/browse_test.dart -d macos --dart-define=INTEGRATION_SKIP_BROWSE=true
```

### 测试依赖 ffmpeg

HLS 合并相关集成测试需要本机可用的 `ffmpeg`。在 `engine/` 目录执行：

```bash
./scripts/fetch_ffmpeg.sh
```

脚本会将当前平台的 `ffmpeg` 复制到 `engine/vendor/ffmpeg/{os}-{arch}/`（例如 macOS Apple Silicon 为 `macos-aarch64/ffmpeg`）。详见 [`engine/vendor/ffmpeg/README.md`](engine/vendor/ffmpeg/README.md)。

## 应用 UI（Plan 5）

主流程：启动应用 →「添加」粘贴 URL → 解析并入队 →「任务」查看进度 →「片库」播放已缓存内容。

Windows、macOS 与 Android 版 HLS 下载会把 `ffmpeg` 打进应用包。构建前请在 `engine/` 执行：

```bash
./scripts/fetch_ffmpeg.sh              # macOS / Linux / Windows 宿主与桌面版
./scripts/fetch_ffmpeg_android.sh      # Android 各 ABI（真机与模拟器）
```

Windows 构建请在 Git Bash 中运行宿主脚本。发布包中的 `ffmpeg.exe` 与应用主程序同目录，发布流程会验证它可以启动。

发布 Android 包时建议使用分 ABI 构建以减小体积：

```bash
cd app && flutter build apk --release --split-per-abi
```

```bash
cd app
flutter pub get
flutter run -d macos   # 或 android / ios / windows
flutter test
# CI 与发版均验证完整 U1–U3（含播放进度回写）
flutter test integration_test/ui_test.dart -d macos
```

规格见 `docs/superpowers/specs/2026-08-11-app-ui-player-design.md`。

## 内置浏览（Plan 6a）

主路径：添加页粘贴 URL → 解析返回 **NeedsBrowser** →「打开内置浏览」→ 浏览页加载该页 →「解析本页」→ 向导「下载」。也可直接点「浏览」，在地址栏打开页面后点「解析本页」（带着当前页 Cookie / Referer）。

Android / iOS / macOS 使用官方 `webview_flutter`（NavigationDelegate + 注入脚本）。Windows 使用 `webview_win_floating`（WebView2）。Android TV 隐藏浏览入口。

```bash
# 本地交付必须通过 U6（不要加 INTEGRATION_SKIP_BROWSE）
cd app && flutter test integration_test/browse_test.dart -d macos

# U7（video src 嗅探候选）5 秒内无条目时可 skip，不是门禁
# flutter test integration_test/browse_test.dart -d macos --dart-define=INTEGRATION_SKIP_BROWSE=true
```

## 系统分享与深链（Plan 6b）

主路径：Android / iOS 系统「分享」选中本应用 → 主 App 打开添加 Tab 并预填 `http(s)` URL → 用户手动点「解析」（与粘贴行为一致，不自动下载）。

- Android：`MainActivity` 将 `ACTION_SEND` 文本归一为 `sniffvault://add?url=<encoded>`，供 `app_links` 读取。
- iOS：Share Extension（`platforms/share_ingress/ios/ShareExtension/`）读取分享载荷后 `extensionContext.open(sniffvault://…)` 唤起主 App。
- Flutter：`DeepLinkHost` 解析深链后 `router.go('/add?url=…')`；无效载荷打开 `/add` 并 SnackBar 提示。

```bash
# U8 门禁（本地交付必须通过）
cd app && flutter test integration_test/deep_link_test.dart -d macos
```

规格见 `docs/superpowers/specs/2026-09-08-system-share-design.md`。

## 播放页分集与嗅探补全（Plan 9）

分集列表 URL 多为播放页，真实 m3u8/mp4 可能在页面脚本或 AJAX 响应中。批量入队后 Worker 会先尝试静态解析直链；若播放页无内嵌媒体，子任务进入 **待嗅探**（`needs_sniff`），不会把 HTML 标为已完成。

主路径：

1. **分集播放页入队** — 浏览页「解析本页」→ 向导批量选集 → 子任务 `source_url` 为各集播放页
2. **待嗅探** — 任务页展开父任务，子任务显示「待嗅探」；父任务汇总「N 个子任务，M 待嗅探」
3. **嗅探补全** — 点「嗅探补全」→ 跳转内置浏览（经 `batchSniffParentIdProvider` 传递父任务 ID，**不**写入 URL query）→ 按集序串行加载播放页、嗅探候选并写回 `resolved_media_url` → 自动继续下载
4. **片库播放** — 下载完成后在片库播放已缓存分集

批量补全会自动切换播放页，每集等待约 15 秒。若网页要求点击播放，请在切到该集后点击播放器。超时未找到候选的分集会保留「待嗅探」，其余分集继续处理，之后可以再次点击「嗅探补全」。

批量补全期间暂停手动导航。播放页跳转到其他地址或候选被拒绝时，该集保留「待嗅探」。取消会停止后续补全，已入队的下载继续执行。解析和嗅探按 HTTP(S) 地址的路径后缀识别 MP4、WebM 和 HLS，保留查询参数。WebM 直接保存为 .webm 文件，Flutter 与 Rust 需一起重新构建。

页面持续发起请求时，浏览器每隔约 300 毫秒汇总新候选。每集的等待时间包含打开页面的时间，导航卡住时也可以取消。再次访问相同地址时会丢弃上次访问尚未返回的鉴权和解析结果。

单集也可在浏览中手动打开播放页、从嗅探候选入队（现有流程）。Android TV 无内置浏览，待嗅探任务需在手机/电脑上补全。

规格见 `docs/superpowers/specs/2026-09-08-player-page-resolve-design.md`。

## 局域网投送（Plan 7）

主路径：发送端（手机/桌面）在片库或播放器点「投送到 TV」→ 选择已配对 TV → 发送端经 LAN HTTP 推送脱敏元数据，TV 从发送端拉取已缓存文件播放。TV 端在设置中开启「允许局域网投送」后显示 6 位 PIN 供发送端配对。

- 仅投送**已缓存分集**；`CastMetadata` 不含 `source_url`、Cookie 等鉴权信息。
- 各端片库独立；投送为临时拉流，不同步 SQLite。
- Android TV 另提供 Leanback 本地片库与投送接收播放（`CastReceiverHost`）。

```bash
# U10 门禁（本地交付必须通过）
cd app && flutter test integration_test/cast_test.dart -d macos
```

规格见 `docs/superpowers/specs/2026-09-08-lan-cast-tv-design.md`。

## 片库删除（Plan 9a）

片库详情 → ⋮ → 删除；Series（≥2 集）可对单分集删除。默认同时删除本地缓存文件。9a 发版 tag：`v0.1.1`。

```bash
cd app && flutter test integration_test/library_delete_test.dart -d macos
```

规格见 `docs/superpowers/specs/2026-09-08-library-management-design.md`。

## 片库重命名与 Series 合并（Plan 9b）

片库详情 → ⋮ → 重命名条目或分集；可将同基础剧名同季数的原剧和副本合并为一个，idx 冲突时保留目标分集及其播放进度。合并不修改磁盘文件名。

U11b 为 **Engine 级** merge 冒烟（经 `EngineHost` / FFI，不走完整 UI 向导）：准备同一季的原剧和副本各 1 集 → `mergeLibraryItems` → 片库剩 1 条 Series、目标下 2 分集。

```bash
cd app && flutter test integration_test/library_rename_merge_test.dart -d macos
```

规格见 `docs/superpowers/specs/2026-09-14-library-rename-merge-design.md`。

## 片库海报（Plan 9c）

新完成任务入库时自动下载 `og:image` 封面至 `media_dir/.posters/` 并展示；历史条目可在片库详情 → ⋮ → **抓取封面** / **刷新封面** 手动补抓。封面仅存本机，LAN 投送元数据不含海报路径。

U11c 为 **Engine 级** 冒烟（经 `EngineHost` / FFI）：SQLite 种子写入 `poster_path` → `listLibrary` 回读 → `removeLibraryItem(deleteFiles: true)` 删除 `.posters` 文件。`enqueueSingle` 自动挂封面与 `refreshLibraryPoster` 由 Rust `library_poster` / `library_poster_ffi_test` 覆盖。

```bash
# Engine
cargo fmt --manifest-path engine/Cargo.toml --all -- --check
cargo test --manifest-path engine/Cargo.toml
cargo clippy --manifest-path engine/Cargo.toml --all-targets --all-features -- -D warnings

# Flutter widget + U11c 集成（macOS）
cd app && flutter test
cd app && flutter test integration_test/library_poster_test.dart -d macos
```

规格见 `docs/superpowers/specs/2026-09-14-library-poster-design.md`。

## 设置与失败任务重试（Plan 9d）

分集都已结束时，有失败的剧集归入「失败」，其余只要有分集被取消就归入「已取消」，全部下载成功才归入「已完成」。已完成分集仍可在片库播放。启动时会重新汇总旧版本中含取消分集、仍显示进行中的任务组。

暂停保留下载断点。取消会清除该分集的临时下载数据，之后可单独还原。遇到磁盘空间不足时，先释放空间，再点暂停任务的恢复按钮即可继续调度。

设置页 **媒体目录** 旁可 **选择文件夹**（仅采用文件夹名写入 `media_dir`；保存后在应用数据目录下创建，不搬移已有缓存）。失败任务可点刷新立即重试，或通过 **修改 URL 重试** 更正 `source_url` 后重新下载。

```bash
cd app && flutter test integration_test/library_settings_retry_test.dart -d macos
```

规格见 `docs/superpowers/specs/2026-09-14-library-settings-retry-design.md`。

**v0.2.0** 已发布，包含 Plan 9a–9d。

## 可交付 v0.1（Plan 8）

- Windows 内置浏览需 [WebView2 Runtime](https://developer.microsoft.com/microsoft-edge/webview2/)。
- 推送 `v0.1.0` 等 `v*` tag 后，GitHub Release 提供 Android APK、macOS zip（解压得 `SniffVault.app`）、Windows zip 与 `SHA256SUMS.txt`。
- iOS 需本地自编译：`cd app && flutter build ios --release`（本仓库 CI 不产出 ipa）。
- Android APK 为默认 debug/未商店签名，侧载需允许「未知来源」。

```bash
# Windows 浏览门禁（本地交付必须通过，含 U6w-cookie）
cd app && flutter test integration_test/browse_test.dart -d windows
```

**U12 真机 QA（非 CI 阻塞，发版前建议）：** 双设备 mDNS 发现、非 loopback `stream_url` 拉流、TV 播放与投送顶替。

## 许可证

本项目采用 [Apache License 2.0](LICENSE) 开源。
