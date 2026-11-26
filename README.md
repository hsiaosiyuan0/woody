# Woody

macOS 代码编辑器。AppKit 窗口承载一个 WKWebView：工具栏、文件树、标签页和面板统一使用 Web 界面与 Solar Linear 图标；正文 14px、辅助文字 13px，通过精简重复信息保持紧凑。代码使用本地 CodeMirror 6 编辑。Go 与 QuickJS 扩展独立执行，应用运行不需要 Node / Electron。默认主题为 One Dark Pro。

**当前已有可运行的 Release App：`dist/Woody.app`。** 本机包为 Apple Silicon、macOS 14+，采用本地 ad hoc 签名。它可以直接打开，也可以复制到 Applications；尚未做 Developer ID 公证发行。

```sh
open dist/Woody.app
```

![Woody 实际调试窗口](docs/screenshots/woody-debug.png)

应用图标由系红围巾的牛仔帽与套索组成，使用浅蓝底、暖棕帽型和柔和的 2D 卡通线条；源图及 imagegen 提示词见 [AppIcon](Assets/AppIcon/README.md)。Solar 的固定版本、原始 SVG 与 CC BY 4.0 署名见 [图标来源](Vendor/Solar/ATTRIBUTION.md)。

## 使用

`⌘⇧O` 打开工程目录，`⌘O` 打开文件，`⌘P` 快速打开，`⌘⇧P` 显示命令面板。编辑支持双栏、共享撤销、查找替换、折叠和增量保存。`⌘B` 构建，`F5` 启动或继续调试；点击代码左侧 gutter 设置断点，调试侧栏显示调用栈、作用域和变量。

- **语言服务**：C / C++ 使用 clangd，Swift 使用 SourceKit-LSP，Python 使用 pylsp，Go 使用 gopls，TypeScript 使用随包配送的原生 TypeScript 7.0.2。通过 View → Language Tools 查看状态、安装支持的工具或指定路径。Swift、clangd 和 LLDB 跟随所选 Xcode 工具链；大型 SDK 按需使用本机安装。
- **构建与调试**：识别 CMake、SwiftPM、Go、Python、TypeScript 和单文件工程。自定义任务放在 `.woody/tasks.json`，调试配置放在 `.woody/launch.json`。主机原生程序使用 LLDB-DAP，Python 使用 debugpy，Go 使用 Delve。编译任务与调试适配器通过本次运行的产物关联。
- **终端与输出**：Terminal 使用 xterm.js 连接真实登录 zsh，支持输入、粘贴、Ctrl-C、窗口缩放和重启。交互任务、运行目标、调试目标与 shell 分会话；Build 和 Debug Console 分别显示构建日志与调试器消息。编辑器、文件树、标签页和终端均有右键菜单，语言 hover 渲染 Markdown 与代码签名。
- **ESP-IDF**：探测本机 SDK，也可在 ESP-IDF → Select SDK 指定。侧栏 ESP-IDF 区选择芯片、串口和 OpenOCD board；提供配置、menuconfig、构建、烧录、串口监视和 GDB/OpenOCD 调试。Serial Monitor 仅在 ESP 工程显示，专用于串口设备。烧录需连接设备，硬件断点需 JTAG。Xtensa 与 RISC-V 路径由 SDK 工具链解析。
- **主题与快捷键**：`⌘,` 打开 Settings。Appearance 可导入或编辑主题 JSON；Keybindings 可编辑用户 / 工作区绑定、查看来源和冲突后 Apply。优先级为用户 → 工作区 → 插件 → 默认，支持 `when` 和双键 chord。
- **扩展**：侧栏 Extensions 可安装本地目录、启用、禁用、卸载和运行命令。内置 QuickJS 插件提供文件头、选区转换，Go 插件提供时间戳、文档统计，主题包不启动执行进程。新增编译 / 调试语言可参考已跑通的 [独立 provider 示例](SDK/Examples/native-provider/README.md)。可参考 [Go SDK](SDK/Go/README.md)、[QuickJS helper](Runtimes/QuickJSHost/README.md) 和 [示例扩展](Extensions)。

设置保存在 `~/Library/Application Support/Woody/User`，工作区覆盖在 `.woody/workspace.json`。Python 调试器与语言工具使用受管目录，不执行全局 pip 安装。TypeScript 关闭自动 npm 类型获取；项目已有的 `node_modules/@types` 仍可读取。

## 从源码构建

需要 Xcode / Swift 6、Go、Bun 和 Python 3。Bun 只用于生成浏览器资产；用户运行 App 不需要 Bun、Node 或 npm。首次构建会获取 QuickJS 源码及原生 TypeScript 压缩包。

```sh
scripts/build-app.sh release
open dist/Woody.app
```

开发构建可用 `scripts/build-app.sh debug`。打包脚本会编译 Go 扩展、QuickJS C helper、PTY exec helper 和 Go DAP/MI 适配器，收集资源与第三方声明，并对 `.app` 做本地签名。当前架构的 Go 插件二进制由脚本生成，不提交 Git。

## 已执行的验证

运行记录及限制见 [交付与验收](docs/07-delivery-plan.md) 和 [实现状态](planning/implementation-status.md)。最新 [Solar 与界面精简验收](planning/results/solar-refinement.json) 已在可见窗口通过 Hover 定位、绘制和完整 App 交互回归；示例提示仅显示一份签名，正文与不同 overload 保留。此前 [Web 工作区验收](planning/results/web-workbench.json) 覆盖真实右键剪贴板、zsh 交互、输出隔离、鼠标断点 / F5 / LLDB 及工作区清理。已有真实工具链证据还包括六种语言的补全、定义、hover、格式化、重命名及诊断；Python / Go 调试；ESP-IDF Xtensa 构建以及 ESP32 QEMU 的 GDB 断点、变量和单步。

```sh
scripts/run-app-smoke.sh                   # 打包 App：编辑、主题、快捷键、插件、构建、LLDB
Fixtures/run-interactive-terminal-smoke.sh # 真实 zsh：Unicode、输入、resize、Ctrl-C、清理
Fixtures/run-build-debug-smoke.sh --matrix # C / C++ / SwiftPM 的真实构建调试
Fixtures/run-language-debug-smoke.sh       # 需要已安装 debugpy / Delve
Runtimes/QuickJSHost/smoke.sh               # 真实 QuickJS / Go runtime 与生命周期
scripts/run-app-benchmark.sh              # Release footprint 与编辑测量；每次使用新输出目录
```

默认 App smoke 需要解锁并显示桌面，包含悬浮卡片实际定位、置顶与绘制检查。锁屏时可显式使用 `scripts/run-app-smoke.sh --allow-occluded` 继续功能检查；报告会将 Hover 视觉检查记为未测，不生成可见绘制或帧耗时结论。

性能报告区分宿主、WebKit 和工具成本，区分同步编辑 CPU 时间与下一帧代理。锁屏时 WebKit 暂停动画帧，报告会保留缺口，不生成虚假的时延。本轮未重测帧耗时，先前基线绑定其原始二进制。用户已确认先前交付版实际 Rime 输入、候选和一次撤销正常；本轮 App 另行通过原生 Unicode 输入和撤销。物理 ESP32 烧录 / JTAG、RISC-V 工具链与物理按键到显示验收仍有环境限制，详见验收记录。TypeScript 首版提供编辑和构建，不包含浏览器 / Node 调试器。

## 实现入口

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

Git 仓库仅在本地初始化，尚未关联远端。Woody 自身源码尚未指定开源许可证。
