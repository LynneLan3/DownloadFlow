# DownloadFlow — MVP 技术验证（macOS 原生）

<img src="docs/logo.png" width="104" align="right" alt="DownloadFlow 图标">

![DownloadFlow 浮窗悬浮在 Chrome 全屏页面之上](docs/screenshots/01-panel-over-fullscreen.png)

一个常驻菜单栏的 macOS 小工具：监听下载目录，在文件下载完成的瞬间，在当前屏幕右上角弹出一个
**不抢焦点、不退出浏览器全屏** 的悬浮面板；ZIP 自动列出内部文件，勾选后即可把文件直接从面板拖进
网页上传区（Chrome / ChatGPT 等），整个过程不需要打开 Finder，也不需要手动解压。

- 平台：macOS 13+（Apple Silicon / arm64），Swift + AppKit，**零第三方依赖**（`swiftc` 直接编译；只需 Xcode Command Line Tools）
- 所有解析、解压、校验均在本机完成，不联网、不调用 AI
- 原始下载文件只读，绝不修改、移动或删除
- 开源协议：MIT

## 快速开始

### 安装包（DMG）

```bash
./scripts/package_dmg.sh          # 编译并打包 → dist/DownloadFlow-0.1.0.dmg
open dist/DownloadFlow-0.1.0.dmg  # 把 DownloadFlow.app 拖进 Applications
```

DMG 带图标位置、自定义窗口背景和卷图标（由 `dmgbuild` 生成，首次运行会自动装到
`artifacts/dmgvenv`，不污染系统 Python；网络不可用时退回普通 `hdiutil` 镜像）。
包内是 ad-hoc 签名、未 notarize：本机打出的包没有隔离属性，双击即可运行；拷到别的 Mac 若被
Gatekeeper 拦下，右键 → 打开 一次即可。

![DownloadFlow 图标与文字标志](docs/logo-wordmark-light.png)

图标与品牌素材：`docs/logo.png`（1024 应用图标）、`docs/logo-wordmark-light.png` /
`docs/logo-wordmark-dark.png`（浅色 / 深色背景横版）；应用图标本体是 `Resources/AppIcon.icns`，
由 `tools/make_icon.swift` 绘制，横版由 `tools/make_wordmark.py` 合成，DMG 背景由
`tools/make_dmg_bg.py` 绘制。

### 从源码编译

```bash
# 1. 编译（产物 build/DownloadFlow.app，ad-hoc 签名）
./scripts/build_app.sh

# 2. 启动（菜单栏出现下载图标后即开始监听 ~/Downloads）
open build/DownloadFlow.app
```

日常使用：

1. 浏览器里任意下载一个 `.zip` 或普通文件（PDF / CSV / PNG…）。
2. 下载落盘稳定后（约 0.6 秒去抖）面板自动出现在当前屏幕右上角；不激活 App、不抢键盘焦点，
   浏览器全屏保持原样。
3. ZIP 会展开显示内部每个文件（可勾选单个/多个，或「全选」）；普通文件显示为单张可直接拖拽的卡片。
4. 按住任意文件行（或卡片）直接拖到网页上传区松手即可。ZIP 条目在拖拽开始时才会解压到缓存目录。
5. 点击卡片右上角 `✕` 可移除对应卡片（不删除原始下载文件）。

面板行为要点：

- `NSPanel` 子类（`NonActivatingPanel`）+ `.nonactivatingPanel` + `LSUIElement`，配合
  `fullScreenAuxiliary`、`canJoinAllSpaces`、`stationary`，因此可悬浮在 Chrome 原生全屏 Space 之上，
  切换标签页、切换桌面 Space 后仍然可见可用。
- 鼠标事件只在面板内生效（`acceptsFirstMouse`），不会把前台 App 切走。
- 面板只显示最近下载的若干项（当前上限 8），不会无限增长。
- 菜单栏有常驻图标：可「在 Finder 中打开监听目录」或「退出 DownloadFlow」。
- 界面中/英双语：默认跟随系统语言，也可用 `--lang en|zh` 或环境变量 `DOWNLOADFLOW_LANG=en` 强制指定。

## 30 秒演示视频

[![DownloadFlow 30 秒演示视频封面](docs/demo-poster.jpg)](https://github.com/LynneLan3/DownloadFlow/releases/download/v0.1.0/DownloadFlow-demo-30s.mp4)

30 秒、1920×1080、30fps、全英文文字的产品短片（[Releases v0.1.0](https://github.com/LynneLan3/DownloadFlow/releases/tag/v0.1.0) 附件 `DownloadFlow-demo-30s.mp4`，15 MB；源文件生成在 `recordings/`，不随仓库提交）：

| 时间 | 场景 | 内容 |
| --- | --- | --- |
| 0–6s | The Problem | `Download. Unzip. Find. Upload. Repeat.` 旧流程的每一步 |
| 6–11s | Introducing DownloadFlow | 全屏 Chrome 里 ZIP 下载完成，浮窗自动出现在右上角 |
| 11–22s | The Magic | 展开 ZIP 文件列表 → 勾选两个 CSV → 直接拖入网页 → `Received 2 files`，全程不离开全屏 |
| 22–26s | Built for Simplicity | 菜单栏常驻图标 + 桌面浮窗；`Native macOS • Swift + AppKit • 100% Local • Open Source` |
| 26–30s | Closing | `Download to Upload. Without the Detour.` + GitHub 地址 |

片中浮窗、拖拽、上传与 SHA-256 结果来自本应用在本地验收页上的真实录屏（配乐与 UI 音效为合成）；为做到全英文画面，
Scene 1 的 Finder / 归档工具步骤与 Scene 4 的桌面、菜单为动态图形演绎，菜单文案取自应用内真实英文文案。

## 验证与验收

### 1. ZIP 安全解析自测（含恶意样本）

```bash
./build/DownloadFlow.app/Contents/MacOS/DownloadFlow --selftest fixtures > artifacts/selftest.json
```

结果（`fixtures/` 下正常包 1 个 + 恶意样本 5 个）：

| 样本 | 结果 |
| --- | --- |
| `analytics-q4.zip`（5 个文件，含目录条目） | 通过，5 个文件 SHA-256 与 Python `zipfile` 逐一一致 |
| `malicious-traversal.zip`（`../escape.txt`） | 拒绝：路径穿越 |
| `malicious-absolute.zip`（`/tmp/...`） | 拒绝：绝对路径 |
| `malicious-symlink.zip`（符号链接条目） | 拒绝：符号链接 |
| `malicious-duplicate.zip`（重复条目） | 拒绝：重复条目 |
| `corrupt-crc.zip`（CRC 损坏） | 拒绝：CRC 校验失败 |

解析实现另有限制：总解压体积、单文件大小、条目数、压缩比（防 ZIP 炸弹），并校验解压目标必须落在
本次缓存目录内。

### 2. 端到端真实验收（37/37 通过）

验收脚本会启动一个隔离 profile 的真实 Google Chrome、进入**原生全屏**，用真实鼠标事件
（`tools/axdrive`，逐点移动 + 按下 + 拖动 + 松开）完成全部交互，并把全过程录屏。

```bash
# 前置工具
swiftc -O tools/axdrive.swift -o tools/axdrive   # 真实鼠标/窗口控制（需已授予辅助功能权限）
swiftc -O tools/cdp.swift -o tools/cdp           # 测试用 Chrome DevTools 协议客户端
python3 tools/make_fixtures.py                   # 生成 fixtures（若不存在）
python3 tools/test_server.py &                   # 本地验收页（127.0.0.1:8765）
python3 tools/acceptance.py --video-seconds 95
```

最近一次运行：`2026-12-23T00:09:32`，**37/37 通过**，`drag_mode = real`。页面上的 Download 按钮同样用真实鼠标点击触发
（纯脚本点击会被 Chrome 视为「自动下载」并拦截同站第 2 个下载）；宿主界面为简体中文，测试 Chrome 使用英文界面（`--lang=en-US`）。

产物：

| 文件 | 内容 |
| --- | --- |
| `artifacts/acceptance/report.json` | 37 项检查逐条结果 + 证据（窗口坐标、焦点进程、粘贴板类型、SHA-256 比对…） |
| `artifacts/acceptance/screenshots/` | 14 张关键节点全屏截图（`01` 全屏浮窗 … `08` 全选、`10` 关闭卡片） |
| `artifacts/acceptance/downloadflow-acceptance.mov` | 95 秒全程录屏（真实鼠标拖拽可见，约 120 MB，运行后本地生成，不随仓库提交） |
| `artifacts/acceptance/events.jsonl` | DownloadFlow 本次运行的结构化事件日志 |
| `artifacts/selftest.json` | ZIP 自测结果 |

![全选 ZIP 内 5 个文件](docs/screenshots/02-all-five-selected.png)

对照原始「核心验收」逐项结论：

| 原始验收项 | 结论 | 证据摘要 |
| --- | --- | --- |
| Chrome 原生全屏状态下，下载 ZIP 后自动弹出浮窗 | ✅ | `chrome-fullscreen`（`windowState=fullscreen`）+ `zip-panel-auto`：下载完成即触发 `panel_shown` |
| 浮窗不抢占焦点、不导致退出全屏 | ✅ | `zip-panel-no-focus-steal`：前台仍为 Chrome，面板 `is_key=false`，App 未激活；`zip-panel-fullscreen-kept` |
| 切换浏览器标签页及全屏空间后仍可使用 | ✅ | `tab-switch-visible/back`（新标签页 about:blank 再切回）；`space-switch-other/back`（切到 TextEdit 普通空间再回全屏空间，面板窗口坐标始终 `(1046,14)` 不变） |
| 正确展示 ZIP 内部文件 | ✅ | `zip-parse`：5 个文件路径/大小正确；截图 `01`、`08` |
| 单个或多个 CSV 可直接拖入上传区域 | ✅（本地验收页） | `multiselect-clicks` 真实点击勾选 2 个 CSV；`drag-multi-csv-pasteboard` 粘贴板含 `public.file-url` ×2；`drag-multi-csv-accepted` drop 动作为 copy；另 `all-five-zip` 一次拖出全部 5 个文件 |
| 普通 PDF、图片也可以直接拖拽上传 | ✅（本地验收页） | `invoice.pdf`、`metrics.csv`、`snapshot.png` 各自触发浮窗并被真实鼠标拖入、页面接受 |
| 上传文件内容与原始文件完全一致 | ✅ | 7 次拖拽共 10 个文件全部字节一致：ZIP 内文件与 `zipfile` 解出的内容比对、普通文件与 `fixtures/` 原文件比对（证据里是两端 SHA-256） |
| 整个流程无需打开 Finder 或手动解压 | ✅ | 验收全程只使用浏览器页面、浮窗与鼠标拖拽；解压由 App 在拖拽开始时自动完成；另测真实点击 `✕` 关闭卡片（`close-button`） |

### 关于真实 chatgpt.com 的边界说明

按要求「优先验证全屏浮窗和跨应用拖拽」，自动化验收的投放目标是本地验收页
（`browser-test/upload-target.html`，由 `tools/test_server.py` 提供）：它接收浏览器原生 drop 事件里的
`File` 对象，并原样存盘供 SHA-256 比对。App 发出的是系统级 `public.file-url` 拖拽（与从 Finder 拖文件
完全相同的机制），因此任何支持文件拖放上传的网页（包括 chatgpt.com）都会以相同方式接收；但
**在已登录的真实 chatgpt.com 会话上的人工投放未包含在本次自动化证据中**（隔离测试 profile 未登录）。
如需人工确认：用日常 Chrome 打开 chatgpt.com，下载 `fixtures/analytics-q4.zip`，从浮窗把 CSV 拖进
对话框的附件区域即可。

## 目录结构

```
Sources/DownloadFlow/
  main.swift            入口、--selftest、--version、启动参数
  L10n.swift            中/英界面文案（--lang en|zh 或 DOWNLOADFLOW_LANG，默认跟随系统）
  AppDelegate.swift     菜单栏 App 生命周期、接线
  DownloadsWatcher.swift 目录监听（FSEvents 派发的 DispatchSource）+ 落盘稳定去抖
  ZipArchive.swift      ZIP 中央目录解析、安全校验、按需解压（zlib）
  Models.swift          DownloadedItem / ZipEntry 等模型
  PanelController.swift 非激活 NSPanel、面板布局与卡片视图、拖拽源（NSDraggingSource）
  EventLog.swift        JSONL 结构化事件日志（供验收取证）
Resources/Info.plist    LSUIElement=true、CFBundleIconFile=AppIcon 等
Resources/AppIcon.icns  应用图标（由 tools/make_icon.swift → AppIcon.png → iconutil 生成）
Resources/dmg-background*.png  DMG 窗口背景（640x420 @1x / @2x）
scripts/build_app.sh    编译 + 打包 + ad-hoc 签名
scripts/package_dmg.sh  编译并产出 dist/DownloadFlow-<version>.dmg
scripts/dmg_settings.py DMG 布局（背景、图标位置、卷图标；dmgbuild 设置）
browser-test/upload-target.html  本地验收页（拖放上传 + 哈希展示）
tools/
  test_server.py        验收页服务（POST 存盘、SHA-256、/api/state）
  make_fixtures.py      生成 fixtures（正常 ZIP、PDF/CSV/PNG、5 个恶意 ZIP）
  axdrive.swift         真实鼠标移动/点击/拖拽、窗口列表、前台 App 查询
  cdp.swift             测试用 CDP 客户端（导航、全屏、标签页、窗口状态）
  acceptance.py         端到端验收脚本
  make_icon.swift       应用图标（CoreGraphics 绘制 1024 母版）
  make_wordmark.py      横版 logo（浅色 / 深色）
  make_dmg_bg.py        DMG 窗口背景
fixtures/               测试样本（由 tools/make_fixtures.py 生成，已随仓库提供）
docs/screenshots/       README 引用的验收截图（全屏浮窗、全选 5 项、关闭卡片后）
docs/demo-poster.jpg   30 秒演示视频封面（视频本体见 GitHub Releases）
docs/logo*.png         logo（1024 图标 + 浅色/深色横版）
dist/                  打包产物（DownloadFlow-0.1.0.dmg；不提交）
tools/launchers/        验收用启动器（TestChrome.app / TestDF.app，内部按自身位置解析仓库根目录）
artifacts/              验收结果（报告、截图、录屏、日志；运行后生成，不提交）
build/DownloadFlow.app  可直接运行的产物（构建后生成，不提交）
```

验收脚本使用的两个启动器内部按自身位置解析仓库根目录，无需改路径；`tools/axdrive`、`tools/cdp`
是需按上文命令自行编译的本地工具（二进制未提交）。

## 调试与配置

- 事件日志默认写到 `~/Library/Logs/DownloadFlow/events.jsonl`。
- 界面语言默认跟随系统（简体中文系统显示中文，其余显示英文）；可用启动参数 `--lang en` / `--lang zh` 或
  环境变量 `DOWNLOADFLOW_LANG=en` 强制指定。浮窗与菜单栏菜单文案均会切换，验收脚本对两种界面均适用。
- 环境变量 `DOWNLOADFLOW_LOG`、`DOWNLOADFLOW_DOWNLOAD_DIR`、`DOWNLOADFLOW_CACHE_DIR` 可覆盖日志路径、
  监听目录和解压缓存目录（验收脚本即用临时目录，避免污染真实下载）。
- 解压缓存位于 `~/Library/Caches/DownloadFlow/extracted/`（按下载项分目录，超过 24 小时的旧目录自动清理）。
- 验收脚本依赖「辅助功能」权限（控制鼠标）；App 本身运行不需要该权限。
- 已知 MVP 取舍：仅支持 ZIP（不含分卷/加密 ZIP，加密包会以错误卡片提示）；不做历史记录、
  账号、偏好设置、开机自启；不做 ZIP 之外的解压；菜单栏菜单仅提供「打开监听目录 / 退出」。

## English summary

DownloadFlow is a small native macOS utility (Swift + AppKit, no third-party dependencies) that watches your
Downloads folder and pops up a non-activating floating panel in the top-right corner of the current screen as
soon as a download finishes — without stealing focus or kicking Chrome out of native fullscreen. ZIP archives
are listed in place (select one, several, or all entries); drag files straight from the panel into any web
upload area (e.g. ChatGPT) and the app extracts the selected entries on demand into a cache directory. Plain
downloads (PDF, CSV, PNG, …) become draggable cards too. Everything runs locally; original downloads are
never modified.

```bash
./scripts/build_app.sh          # needs Xcode Command Line Tools, Apple Silicon, macOS 13+
open build/DownloadFlow.app

./scripts/package_dmg.sh        # build + styled DMG → dist/DownloadFlow-0.1.0.dmg
```

The UI ships in Simplified Chinese and English (follows the system language; force it with `--lang en|zh` or
`DOWNLOADFLOW_LANG=en`), the original app copy stays Chinese.

An automated acceptance harness (`tools/acceptance.py`) drives a real Chrome in native fullscreen with real
mouse events (via `tools/axdrive`) and verifies SHA-256 equality of the uploaded bytes: **37/37 checks pass**.
Run it to regenerate `artifacts/acceptance/report.json`, screenshots and the screen recording.

A 30-second, 1080p English demo video is attached to the [v0.1.0 release](https://github.com/LynneLan3/DownloadFlow/releases/tag/v0.1.0).
The app icon is drawn by `tools/make_icon.swift` (CoreGraphics); `scripts/package_dmg.sh` builds a styled
drag-to-install DMG (ad-hoc signed, not notarized).

## License

MIT © 2026 LynneLan3 — see [LICENSE](LICENSE).
