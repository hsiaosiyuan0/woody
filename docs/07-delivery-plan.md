# 实施拆分与验收

本轮完成的是**产品与技术设计**。以下P0–P4均为后续实现计划，当前全部未开始；未建立能启动的App，也未执行语言、编译、调试或硬件验收。不用占位main、空Package.swift或假绿色测试替代这些交付。

## 1. 先证明成本最高的部分

第一条纵向路径：打开C++文件 → CM输入与中文IME → native增量保存 → clangd补全 → CMake build → 本次artifact → lldb-dap断点 / 单步。它同时验证native壳层、WebKit视觉、版本桥、扩展注册、任务和调试；不先建设插件市场或实现一堆只返回空结果的SDK。

紧接着做ESP-IDF真实路径，尽早暴露Go DAP↔MI桥工作量，不能留到界面完成后才发现设备调试路径不可用。Swift/Python/Go/TS共享同一协议层，各自补工具链适配和真实fixture。

## 2. 里程碑和可以并行的工作

| 阶段 | 必须交付 | 依赖 / 可并行 | 退出证据 |
|---|---|---|---|
| P0 编辑技术spike | 可运行SwiftUI App，单WK/双pane，CM6本地bundle，OneDarkPro映射，增量mirror/save，中文IME，release profile | App/EditorBridge与字体视觉可并行；共同遵守bridge契约 | PF-01/03/04/06基准，IME/undo/save竞态；若失败先调整架构 |
| P1 编辑产品与平台 | 文件树、tabs/search/palette、主题/快捷键UI、配置hot reload、cold recovery；QuickJS helper、Go SDK、统一registries与ProcessSupervisor/PTY | Core/AppShell、插件runtime、任务/PTY可并行；SDK先生成共同wire类型 | UX-02/03/04、真实两类插件示例、禁用后registration和进程回收、PF-07/08/09 |
| P2 六类LSP | Swift LSP client、按需server manager、六类grammar/adapters、工具管理页、native TS发行variant与toolchain lock | 共用LSP wire完成后可分语言接入；不各写一个客户端 | LS-C/SW/PY/GO/TS/UTF/LIFE全部fixture记录；无Node PATH过程trace |
| P3 通用编译与主机调试 | Task DAG/cancel/output/matchers、artifact store、CMake/SwiftPM/Go/Python/nativeTS providers、DAP client、LLDB/debugpy/Delve、任务PTY | DAP客户端与build provider可并行，按schema交汇；Go MI bridge此时并行实现 | C/C++和Swift真实断点/单步/变量，Python/Go实际debug，build失败不跑旧artifact，取消清理 |
| P4 ESP-IDF与完整性能收口 | IDF探测/env、configure/menuconfig/build/flash/monitor、DeviceProvider、OpenOCD、Go DAP↔MI、两架构板卡；release打包 | IDF build/device与MI adapter分工，共享资源租约/产物；依赖P1/P3基础 | Xtensa ESP32与RISC-V ESP32各真实验收，完整PF/UX回归、峰值内存及长时间平台期 |

P1中`PTY`为任务终端，不增加通用shell产品。实现工作可以并行，但一个人负责核心协议/类型归并，另一人对输入和process lifetime做交叉review；共享模块不同时重写。首次原型通过前不承诺交付日期或虚构天数。

## 3. 内置插件交付清单

| 插件包职责 | 默认runtime | 需要交付的具体内容 |
|---|---|---|
| `woody.theme` / editor commands | declarative + Host native handlers | OneDarkPro token JSON、主题adapter、默认绑定；不启动插件进程 |
| C/C++ language | 声明 + QuickJS resolver | clangd/toolchain/compilation database/settings，C与C++共用兼容server |
| Swift language / SwiftPM | 声明 + QuickJS resolver | toolchain联动、SwiftPM build产物、SourceKit上下文、matching LLDB |
| Python | 声明 + QuickJS resolver | venv选择、受管pylsp依赖集、Jedi环境、debugpy adapter |
| Go | 声明 + QuickJS resolver | gopls、go build/test plan、Delve TCP DAP |
| TypeScript | 声明 + QuickJS resolver | native compiler/server + 标准库、无npm variant、tsconfig、build；Deno可选run |
| CMake | QuickJS | configure/build presets/target/artifact/compileCommands；不参与DAP会话 |
| LLDB | 声明 + QuickJS resolver | stdio descriptor、launch映射、matching toolchain；无需LLDB进App进程 |
| ESP-IDF | QuickJS + 独立Go adapter | SDK env/build/device/flash/monitor/OpenOCD计划；Go桥只处理DAP↔MI |

语言、构建和调试可以拆包维护，即使发行时同目录配送，也通过registry解耦。Go示例插件用于证明外部binary SDK，内置轻resolver不应为“展示Go支持”改成多进程常驻。

## 4. 用户要求逐条覆盖

| 要求 | 本轮可审阅证据 | 后续运行验收 |
|---|---|---|
| 当前目录Git工程 | README、版本化设计/契约/预览、初始commit | App源码后续进入同repo |
| CM6 + SwiftUI | [架构](02-architecture.md)、[bridge](../contracts/editor-bridge.md)、[工作区图](design/woody-workspace.png) | P0真实WK + SwiftUI输入/视觉 |
| 插件、主题、自定义快捷键 | [插件平台](03-plugin-platform.md)、三类manifest、theme/keybinding schema与样例 | P1真实Go/QuickJS执行、主题热切换、冲突与卸载 |
| LSP与C/C++/Swift/Python/Go/TypeScript | [语言矩阵](05-language-services.md)、workspace配置 | P2各语言fixture；不以generic连接代替语言能力 |
| build/debug与LLDB | [构建调试](04-build-debug-embedded.md)、tasks/launch/artifact schema | P3 build→本次产物→断点/单步 |
| ESP32 IDF开发 | [ESP工作流](04-build-debug-embedded.md#7-esp-idf-完整工作流)、资源租约/MI桥设计 | P4 SDK + Xtensa/RISC-V真实板卡 |
| 后续编译调试语言扩展 | Provider/TaskPlan/BuildArtifact/DAP独立契约 | 新语言插件不修改Shell或语言switch |
| Go或QuickJS插件、无Node大runtime | 两种SDK同wire、QuickJS调度、Go sidecar、native TS策略 | 进程树与缺Node环境smoke，非空假插件 |
| 默认OneDarkPro | 源token、[可编辑SVG](design/woody-workspace.svg)、运行时主题样例 | P0/P1 Retina实机与hot reconfigure |
| 内存和渲染高效 | [性能预算与场景](06-performance-plan.md)、not-run结果模板 | PF-01–10、WebKit/inclusive footprint、时延代理/实际显示区分 |
| 先一次完成设计、适度验证 | 本轮完整设计包与一次统一检查 | 分里程碑收口，只在变更/失败时重跑相关项 |

## 5. 主要实施风险与确定的应对

- **WK基础内存和IME质量**：P0先测；输入留CM、stable WK identity、visibleRanges、最少dom、降冷。不能在没有App时宣布180MiB达标。
- **ESP32调试桥**：这是一项实际Go adapter开发，不是几行launch.json。P3就做MI状态与断点/线程/变量vertical slice，P4覆盖真实芯片和探针；若vendor GDB原生DAP成熟，再按ADR决定替换，不临时引入Node adapter。
- **Swift工具链一致性**：SourceKit、swift、lldb-dap与SDK同snapshot；Xcode schemes/iOS不混入首版SwiftPM验收。
- **TS native打包**：跟pin source保存禁npm补丁、配套标准库与更新probe；先用原生LSP完成通用TS，不把Deno当语义等价替代。
- **日志与多插件放大**：输出批处理和global cap，纯声明零进程、QuickJS共享helper，所有工具受同Supervisor管理。以资源曲线证明长期平台期。

## 6. 首版之外但保留接入口

完整Xcode/iOS签名与simulator、远程/SSH容器开发、插件市场、协同编辑、任意第三方CM DOM模块、无限大文件编辑、TS浏览器/Node调试、完整Kconfig GUI。它们不是用户本次设计目标的阻塞项，也不能在界面上冒充已实现。Deno/CDP→DAP已在构建设计定义接法，首版没有TS debugger。

开始实现时先按P0推进，不重新询问已明确的技术选型；产品范围和性能架构有实证矛盾时再提交具体变更供审阅。
