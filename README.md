# Woody

面向 macOS 的代码编辑器：SwiftUI / AppKit 原生壳层，CodeMirror 6 编辑表面，Go / QuickJS 插件。默认 One Dark Pro，内置六类语言的 LSP 接入设计，并通过独立 provider 支持编译、调试与 ESP-IDF。

**当前阶段：产品与技术设计已整理；尚无可运行 App。** 本轮交付设计、可编辑界面图、数据契约、配置样例和实施验收计划。效果图中的代码、设备和构建结果是演示；内存与时延数字是待测目标。

![Woody 主工作区设计](docs/design/woody-workspace.png)

## 阅读入口

| 内容 | 文件 |
|---|---|
| 产品定位、完整操作流程、输入/焦点、主题/快捷键 | [产品与交互](docs/01-product-and-ux.md) |
| 单WK/双pane、文档所有权、增量同步、进程与缓存 | [技术架构](docs/02-architecture.md) |
| Go sidecar、共享QuickJS helper、RPC、Host API与贡献点 | [插件平台](docs/03-plugin-platform.md) |
| Task DAG / BuildArtifact / DAP / LLDB / ESP32 GDB-OpenOCD | [编译、调试与ESP-IDF](docs/04-build-debug-embedded.md) |
| C/C++、Swift、Python、Go、TypeScript的真实服务选择 | [语言服务](docs/05-language-services.md) |
| footprint口径、内存预算、渲染/IME、大文件、性能验收 | [性能计划](docs/06-performance-plan.md) |
| 实施顺序、内置插件清单、要求逐条覆盖 | [交付与验收](docs/07-delivery-plan.md) |
| 重要选型、替代方案及重评条件 | [设计决策](docs/decisions/README.md) |
| schema、bridge协议、工作区/主题/快捷键/构建/调试样例 | [数据契约](contracts/README.md) |
| 可编辑SVG、PNG、设计令牌与来源 | [界面资产](docs/design/README.md) |

## 核心选择

- 每工作区窗口一个 WKWebView，最多两个可见 CodeMirror pane；普通输入不等待Swift往返，标签页不创建新WebView。
- 壳层、文件树、命令面板和调试面板原生绘制；主题和快捷键共享同一registry/token源。
- 主题等声明包零执行进程；轻插件懒起共享QuickJS helper；Go插件为独立stdio可执行文件。应用和内置插件不带Node/Electron。
- LSP客户端与进程生命周期在Swift宿主；TypeScript选择原生Go服务，并在发行variant禁用npm自动类型获取。其他大型SDK按需使用本机工具链。
- 编译器通过TaskPlan与BuildArtifact交付结果，调试统一走DAP。主机C/C++/Swift接LLDB-DAP；ESP32接独立Go DAP↔MI桥、Espressif GDB与OpenOCD。
- 隐藏文档降冷、viewport装饰、按需语言服务、有界输出控制成本；完整性能数据包含WebKit和外部工具，不只看主PID。

首发范围与后续接入口在交付计划明确。下一步实现从P0的输入/视觉/内存原型开始，本轮没有以空工程或mock宣称功能完成。

## 设计交付检查

有 Python 3.10+ 和 uv 时运行一次：

```sh
uv run --no-project --with-requirements scripts/requirements-design.txt python3 scripts/verify_design.py
```

也可在自行创建的Python venv中安装 `scripts/requirements-design.txt` 后执行脚本。检查本地schema、样例、引用、任务图、主题一致性、文档链接、SVG/PNG结构；它不启动App、插件、工具链或硬件，不代表语言/调试/性能验收通过。

本仓库未选择Woody项目自身的开源许可证；第三方主题来源与声明见设计资产目录。初始化仅在本地，不关联远端仓库。
