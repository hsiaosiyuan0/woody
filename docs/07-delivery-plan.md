# 实施与验收记录

2026-11-25：设计阶段已进入可运行实现。`scripts/build-app.sh release` 生成完整 `dist/Woody.app`；不能再用设计图或协议 schema 代替运行结果。本文记录当前证据，原设计中的性能候选阈值仍见 [性能计划](06-performance-plan.md)，未测项目不视为通过。

## 要求与实现

| 原始要求 | 当前实现 | 运行证据 |
|---|---|---|
| 当前目录 Git 工程与实际 App | SwiftPM 工程、打包脚本、图标、资源、原生菜单及 `.app` | 本机 Release 构建、签名与打包 App 集成检查 |
| SwiftUI / AppKit + Web 工作区 + CodeMirror 6 | 原生窗口宿主、单 WK 内紧凑 Web 界面与 xterm、最多双 pane、UTF-16 增量 mirror、保存及共享 undo | 实际 WK 中中文 / emoji 编辑、双栏共享历史、原子保存；行号与内容几何一致；Web 控件、右键剪贴板、真实 PTY、鼠标断点及 F5 调试 |
| Go / QuickJS 插件，无 Node 大运行时 | 原生 Go stdio SDK、嵌入真实 QuickJS 的共享 helper、3 个内置扩展 | 实际运行两类扩展编辑文件；runtime 检查含异步 RPC、内存 / 死循环限制、卸载和进程回收 |
| 自定义主题与快捷键，One Dark Pro 默认 | 设置页、主题导入 / 编辑、用户及工作区 JSON、来源与冲突显示、命令路由 | App 导入并热切换自定义主题；本地 NSEvent 经过原生事件循环执行自定义插件快捷键，disabled 绑定消费检查 |
| C / C++ / Swift / Python / Go / TypeScript LSP | Swift LSP 生命周期与六种真实服务接入、按需安装 / 定位 | 各语言 fixture 的补全、定义、hover、格式化请求、rename edits、didChange 诊断；App 直接调用 clangd 补全 |
| 解耦构建和调试，使用 LLDB | Task DAG、PTY、取消、诊断、BuildArtifact、DAP stdio / TCP；LLDB / debugpy / Delve | C / C++ CMake、SwiftPM 的真实产物 → 断点 → locals 19/23 → evaluate 42 → 单步 → 正常退出；Python venv / Go 独立真实调试 |
| ESP32 IDF 开发 | SDK 环境、芯片 / 串口 / board、reconfigure / menuconfig / build / flash / monitor；原生 Go DAP/MI + vendor GDB / OpenOCD | IDF 5.5.1 Xtensa 完整构建及 compile_commands；真实固件在 Espressif QEMU 中经 Woody MI 桥命中 app_main、读取变量、求值、单步、detach |
| 后续语言 / 编译 / 调试扩展 | 可注册 languageServer、build/task provider、debugAdapter；独立 TaskPlan / artifact / DAP 契约；Host process / fs API | 独立 [原生构建调试示例](../SDK/Examples/native-provider/README.md) 经真实 QuickJS Host process 定位 compiler / SDK，发布当前产物，再通过注册的独立 LLDB adapter 命中断点、求值 42、单步和退出；无需修改 App 的语言 switch |
| 内存和渲染效率 | 标签复用 WK、隐藏 clean 文档 LRU、文本变更不逐键发布 Workspace、viewport 编辑、有界输出、按需工具进程 | Release 空工作区及 10×100 KiB 报告；具体数值、覆盖范围和帧测量限制见实现状态 |

## 可复现入口

- App：`scripts/run-app-smoke.sh`。使用临时工程和独立 `WOODY_DATA_DIR`，报告、实际窗口 / 编辑器截图在输出的 `/tmp/woody-app-smoke.*`。
- C / C++ / Swift：`Fixtures/run-build-debug-smoke.sh --matrix`。真实 CMake / SwiftPM / LLDB；同时检查 PTY 及取消整个进程组。
- Python / Go：`Fixtures/run-language-debug-smoke.sh`。Python 目标为没有安装 debugpy 的项目 venv，由独立受管 adapter 驱动；Go 使用 Delve TCP DAP。
- ESP：`Fixtures/run-embedded-debug-smoke.sh <已构建工程目录> [ESP-IDF SDK]`。构建合并 QEMU flash 镜像，运行 CPU / ROM / flash 与真实 GDB，不执行物理烧录。
- LSP：`scripts/LanguageSmoke.swift` 与 `scripts/TypeScriptNoNodeSmoke.swift`，使用 Language / Transport 的真实实现；后者验证 ATA 开启对照组触发 spy、Woody 设置关闭后 spy 为零。
- 扩展：`Runtimes/QuickJSHost/smoke.sh`。使用真实 QuickJS 引擎及编译后的 Go 扩展；App 检查另行证明真实文档编辑。
- 性能：`scripts/run-app-benchmark.sh [新的结果目录]`。LaunchServices 独立实例、SDK physical footprint、开发脚本 opt-in coalition 归属探测（不链接发行 App）；原始样本在 ignored 的 `planning/results/local`。

## 尚未有足够证据的验收

1. Release 已取得 120 次前台 rAF 代理样本，输入还原通过；具体数值见 [基线记录](../planning/results/release-baseline.json)。这是软件调度代理，不是物理按键到显示，原 16.7 ms 候选阈值不视为通过。用户已在实际运行的交付 App 中使用平时的 Rime 输入“中文测试”，确认中文、候选和一次撤销均正常，记录见 [App 验收结果](../planning/results/app-integration.json)。本地合成键的 ASCII 结果不作为 IME 证据；可选 `--native-ime` 仍保留为单独实验。
2. 未连接 ESP32 / JTAG。Xtensa 的 SDK 构建与 QEMU 调试已经执行，物理 flash、serial、OpenOCD / JTAG 未执行。现有 IDF 安装缺少 `riscv32-esp-elf-gcc/g++`，ESP32-C3 reconfigure 返回缺失工具链；不记作 RISC-V 构建或调试通过。
3. PF-01–10 原计划中的完整长时间曲线、冷启动 p95、200 标签循环、10 MiB / 极长行、120 Hz 显示仍不能由短场景推导。数值预算是候选目标，不自动涂绿。

这些边界保留在交付记录中；不使用设计稿截图、模拟协议服务或更改通过阈值填补缺口。完整 Xcode / iOS、远程工作区、插件市场、任意第三方 DOM 模块、无限文件及 TypeScript 浏览器调试维持首版之外的既定范围。
