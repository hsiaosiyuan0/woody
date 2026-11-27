<p align="center">
  <a href="Assets/AppIcon/README.md"><img src="Assets/AppIcon/woody.png" width="128" height="128" alt="Woody 应用图标，一只伏在枫木年轮上的锹甲"></a>
</p>

<h1 align="center">Woody</h1>

<p align="center">
  <strong>做自己的编辑器，缺什么就加什么。</strong><br>
  从一款能跑起来的 macOS 编辑器出发，用自己的 LLM 继续改。
</p>

<p align="center">
  <a href="#woody-的思路">设计思路</a> &nbsp;·&nbsp; <a href="#从源码构建">快速开始</a> &nbsp;·&nbsp; <a href="#给自己的-woody-加个功能">写个插件</a> &nbsp;·&nbsp; <a href="README.md">English</a>
</p>

<p align="center">
  <a href="docs/screenshots/woody-debug.png"><img src="docs/screenshots/woody-debug-detail.png" width="860" alt="Woody 在 C 函数的断点处暂停，侧栏显示调用栈、局部变量和断点"></a>
</p>
<p align="center">
  <a href="docs/screenshots/woody-debug.png">完整调试窗口</a> &nbsp;·&nbsp; <a href="docs/screenshots/woody-workbench.png">项目文件树</a> &nbsp;·&nbsp; <a href="docs/screenshots/woody-hover.png">符号悬停提示</a>
</p>

## Woody 的思路

你需要怎样的 IDE，取决于手头的项目。每天重复的编辑操作，可以写成 QuickJS 或 Go 插件。项目有专用的编译器，就把它接进来。有时你想改的，只是一个快捷键或一套配色。Woody 遵循 KISS 原则，让编辑器用起来顺手，把时间留给项目本身。

仓库里的 macOS 版本就是一个可以照着改的例子。CodeMirror 6 负责编辑，原生宿主负责读写文件、运行工具。想让 Woody 跑在另一个平台上，可以先请自己的 LLM 跟一遍「打开文件」的调用，看看哪些编辑逻辑可以复用、哪些系统接口需要适配。[macOS 宿主接口](Sources/WoodyApp/EditorController.swift) · [编辑器实现](Editor/src/editor.ts)

## 从源码构建

在 **macOS 14 或更高版本**上，准备好带 Swift 6 的 Xcode、Go、Bun 和 Python 3。

```sh
git clone https://github.com/hsiaosiyuan0/woody.git
cd woody
scripts/build-app.sh release
open dist/Woody.app
```

首次构建会安装编辑器依赖，并按需下载原生 TypeScript。QuickJS 源码随仓库提供。开发构建可将 `release` 换成 `debug`。

### 从终端打开 Woody

在 Woody 里按 `⌘⇧P`，运行 **Install 'woody' Command in PATH**，就会在 `~/.local/bin/woody` 创建命令链接。移动 `Woody.app` 后，再运行一次即可更新链接。如果终端找不到 `woody`，把 `export PATH="$HOME/.local/bin:$PATH"` 加到 shell 配置文件里。

```sh
woody                      # 打开 Woody，或把已有窗口切到前台
woody .                    # 把当前目录作为项目打开
woody README.md "笔记/发布计划.md"
```

也可以一起传入一个目录和多个已有文件。例如，`woody . README.md` 会打开当前项目，并在同一窗口选中它的 README。

## 给自己的 Woody 加个功能

假设你经常把几行开发笔记整理成待办清单。用喜欢的编程助手打开这个仓库，就可以这样跟 LLM 说。

> 参照 `Extensions/woody.quickjs-tools` 写一个「转成待办清单」命令，把选中的每个非空行变成 Markdown 待办项。保留原有缩进，按一次 ⌘Z 就能撤销整次编辑。

在 **Settings → Extensions** 安装生成的插件目录，选中几行文字，按 <kbd>⌘</kbd> <kbd>⇧</kbd> <kbd>P</kbd>，运行 **转成待办清单**。如果想用 Go 写插件或接入自己的编译器、调试器，仓库里也有对应的示例。[QuickJS 编辑插件](Extensions/woody.quickjs-tools) · [Go SDK](SDK/Go/README.md) · [构建与调试插件示例](SDK/Examples/native-provider/README.md)

## 使用

| 场景 | 在 Woody 里怎么做 |
| --- | --- |
| 写代码 | C、C++、Swift、Go、Python 和 TypeScript 都有补全、定义跳转和诊断。按 <kbd>⌘P</kbd> 查找文件，也可以分栏编辑。 |
| 写 Markdown | 右键点击 Markdown 文件标签或编辑区，选择 **Show Markdown Preview**，也可以按 <kbd>⌘⇧V</kbd>。边写边看代码块、表格、任务清单和项目里的图片。 |
| 构建和调试 | 按 <kbd>⌘B</kbd> 构建，点行号旁边设置断点，按 <kbd>F5</kbd> 调试，暂停时查看调用栈和变量。 |
| 使用终端 | 在交互式 zsh 里运行命令，构建日志和调试器输出各有面板。 |
| 开发 ESP32 | 在侧栏选择芯片和串口，构建、烧录或监视 ESP-IDF 工程。 |

<details>
<summary><strong>工具配置与快捷键</strong></summary>

`⌘⇧O` 打开工程目录，`⌘O` 打开文件，`⌘P` 快速打开，`⌘⇧P` 显示命令面板。编辑器支持双栏共享撤销历史、查找替换、代码折叠和增量保存。按 `⌘B` 构建，按 `F5` 启动或继续调试。点行号旁边就能设置断点，程序暂停时可以在侧栏查看调用栈、作用域和变量。

- **语言服务**通过 clangd 支持 C 和 C++，通过 SourceKit-LSP、pylsp 和 gopls 分别支持 Swift、Python 和 Go。应用内置原生 TypeScript 7.0.2。打开 **Settings → Tools** 可以查看工具状态、安装支持的工具或指定路径。Swift、clangd 和 LLDB 使用所选的 Xcode 工具链，大型 SDK 按需从本机读取。
- **构建任务**支持 CMake、SwiftPM、Go、Python、TypeScript 和单文件工程。自定义任务放在 `.woody/tasks.json`，调试配置放在 `.woody/launch.json`。调试器可以直接启动本次构建生成的程序。本机原生程序使用 LLDB-DAP，Python 使用 debugpy，Go 使用 Delve。TypeScript 当前支持编辑和构建。
- **终端**通过 xterm.js 连接 zsh 登录 shell，支持输入、粘贴、Ctrl-C、窗口缩放和重启。交互任务、运行目标、调试目标与 shell 各有独立会话。**Build** 显示构建日志，**Debug Console** 显示调试器消息。编辑器、文件树、标签页和终端都有右键菜单，鼠标悬停时可以查看 Markdown 文档和代码签名。
- **ESP-IDF 工程**默认使用 Woody 在本机找到的 SDK。要手动指定，按 `⌘⇧P` 并运行 **Select ESP-IDF SDK…**。在侧栏选择芯片、串口和 OpenOCD 开发板配置后，就能配置工程、运行 menuconfig、构建、烧录、监视串口和用 GDB/OpenOCD 调试。串口监视器仅在 ESP 工程中显示。烧录需要连接设备，硬件断点需要 JTAG。Xtensa 与 RISC-V 工具路径由 SDK 提供。
- **主题和快捷键**都在 **Woody → Settings…**（`⌘,`）里。**Appearance** 可以导入或编辑 JSON 主题。**Keybindings** 可以编辑绑定，查看来源和冲突，然后应用更改。快捷键依次优先采用用户、工作区、插件和默认绑定，支持 `when` 条件和两段式快捷键。
- **插件**可以在 **Settings → Extensions** 里安装、启用、禁用和卸载，也可以在那里运行插件命令。内置 QuickJS 插件支持插入文件头和转换选区，Go 插件可以插入时间戳和统计文档，主题包采用声明式配置。[内置插件](Extensions) · [QuickJS 宿主](Runtimes/QuickJSHost/README.md)
- **工作区的工具栏和状态栏**都能由插件扩展。在 `contributes.menus` 里声明按钮或状态文字，指定靠左或靠右，用 `when` 控制哪些文件或工作区状态下显示。QuickJS 和 Go 都能在运行时更新文字、图标、提示、显隐和可用状态。[QuickJS 顶栏示例](SDK/Examples/native-provider) · [Go 底栏示例](SDK/Examples/workspace-count)

用户设置保存在 `~/Library/Application Support/Woody/User`，工作区设置放在 `.woody/workspace.json`。Python 调试器与语言工具安装在 Woody 管理的目录里。TypeScript 默认关闭 npm 类型自动下载，可以直接读取项目已有的 `node_modules/@types`。

</details>

## 开发参考

<details>
<summary><strong>源码结构与实现入口</strong></summary>

Woody 使用 AppKit 承载 WKWebView，在本地运行 CodeMirror 6。工作台使用 Solar 图标，文件树与标签页使用 VSCode Icons，默认主题是 One Dark Pro。Go 和 QuickJS 插件在应用主进程之外运行。应用图标是一只伏在枫木年轮上的栗红色锹甲。[图标源稿](Assets/AppIcon/README.md) · [Solar 署名](Vendor/Solar/ATTRIBUTION.md) · [VSCode Icons 署名](Vendor/VSCodeIcons/ATTRIBUTION.md)

| 内容 | 位置 |
|---|---|
| 窗口、文件与进程宿主、设置、主题、快捷键 | [Sources/WoodyApp](Sources/WoodyApp) |
| 文档、LSP、任务、调试、扩展管理 | [Sources/WoodyCore](Sources/WoodyCore) |
| 单 WebView / 双 pane 编辑器 | [Editor/src/editor.ts](Editor/src/editor.ts) |
| Web 工作区 / 右键与 hover / 终端 | [workbench.ts](Editor/src/workbench.ts)、[editor-interactions.ts](Editor/src/editor-interactions.ts)、[terminal.ts](Editor/src/terminal.ts) |
| ESP32 DAP ↔ GDB/MI | [Adapters/GDBMI](Adapters/GDBMI) |
| 协议及配置样例 | [contracts](contracts/README.md)、[Fixtures](Fixtures) |
| 设计基线与性能候选目标 | [docs](docs/07-delivery-plan.md) |
| 第三方声明 | [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) |

开发构建可用 `scripts/build-app.sh debug`。打包脚本会编译 Go 扩展、QuickJS C helper、PTY exec helper 和 Go DAP/MI 适配器，收集资源与第三方声明，并对 `.app` 做本地签名。当前架构的 Go 插件二进制由脚本生成，不提交 Git。

</details>

<details>
<summary><strong>验证命令、结果与待测项</strong></summary>

已有验证覆盖六种语言的补全、跳转定义、悬停提示、格式化、重命名和诊断，也覆盖 Python 和 Go 调试、ESP-IDF 的 Xtensa 构建，以及在 QEMU 模拟的 ESP32 上设置 GDB 断点、查看变量和单步执行。界面测试覆盖右键剪贴板、终端输入、输出隔离、鼠标设置断点、F5 与 LLDB。悬停卡片检查覆盖定位、绘制和签名去重，也检查了文档正文和不同重载的显示。[交付与验收](docs/07-delivery-plan.md) · [实现状态](planning/implementation-status.md) · [界面验收](planning/results/solar-refinement.json) · [工作区验收](planning/results/web-workbench.json)

```sh
scripts/run-app-smoke.sh                   # 使用打包后的 App 验证编辑、插件、构建和 LLDB
Fixtures/run-interactive-terminal-smoke.sh # 验证 zsh 输入、Unicode、窗口缩放、Ctrl-C 和清理
Fixtures/run-build-debug-smoke.sh --matrix # 构建和调试 C、C++、SwiftPM 工程
Fixtures/run-language-debug-smoke.sh       # 需要先安装 debugpy 和 Delve
Runtimes/QuickJSHost/smoke.sh              # 验证 QuickJS 和 Go 插件的生命周期
scripts/run-app-benchmark.sh               # 测量 Release 构建的内存占用和编辑耗时
```

默认的 App 测试需要解锁并显示桌面，以检查悬停卡片的位置、层级和绘制效果。锁屏时可以运行 `scripts/run-app-smoke.sh --allow-occluded` 继续功能检查，报告会标出未执行的视觉检查。性能报告分别统计宿主、WebKit 和工具进程的开销，也区分同步编辑的 CPU 时间和等待下一帧的时间。锁屏时 WebKit 会暂停动画帧。每次性能测试使用新的输出目录，记录的基线对应当时测量的应用版本。

先前版本已人工验证 Rime 中文输入、候选选择和一次撤销。App 测试另有原生 Unicode 输入和撤销检查。实体 ESP32 的烧录与 JTAG 调试、RISC-V 工具链构建，以及从物理按键到屏幕显示的端到端延迟仍待验证。

</details>

## 许可

Woody 的自有代码采用 **PolyForm Noncommercial 1.0.0**。欢迎免费学习、修改，并在非商业用途下分享原版或自己的改版。销售 Woody、将改版打包出售等商业用途需要另行取得授权。分享副本时，请附上许可文本或其链接，并保留版权声明。第三方组件和素材沿用各自的许可证。[Woody 许可证](LICENSE) · [版权与第三方声明](THIRD_PARTY_NOTICES.md)
