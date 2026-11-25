# 构建、调试与 ESP-IDF 方案

状态：设计稿，未实现。资料核对日期：2026-11-25。本文定义可直接实现的分层、数据契约、运行时序和验收范围，不代表已经编译、调试或连接过实物设备。

## 1. 核心决定

1. **宿主掌握生命周期，插件提供能力。** Swift 宿主统一管理任务 DAG、子进程、终端、输出、取消、构建产物、设备锁与 DAP 会话。插件描述“用什么工具、做什么步骤”，不自行维护另一套进程管理器。
2. **Build 与 Debug 通过产物契约连接。** 调试器不认识 CMake、SwiftPM 或 ESP-IDF；构建器不认识断点、变量与单步。`BuildArtifact` 把本次构建的可执行文件、固件、符号和编译数据库交给消费者。
3. **桌面 C/C++、Swift 直接使用 `lldb-dap`。** 不把 LLDB 库装进 app 进程，不走依赖 Node 的 VS Code 扩展。Swift 编译器与 LLDB 取自同一 Swift 工具链，不能随意替换为上游 LLVM 的 LLDB。
4. **ESP32 使用 Espressif GDB + OpenOCD。** 内置 Go `woody-gdb-dap` 适配 DAP 与 GDB/MI，作为需要实现的独立模块；不声称桌面 LLDB 可以通用调试 Xtensa/RISC-V。原生 GDB DAP 仅在选定 vendor GDB 通过能力与硬件验证后作为可选路径。
5. **工具链按工作区选择、按需启动。** 内置的是配置、发现、流程和适配器，不把多套编译器、Python、ESP-IDF、Go、Deno 全塞进安装包。默认无需启动 Node；用户自定义 process task 可以运行其已有外部工具。

依据：[LLDB-DAP 官方说明](https://lldb.llvm.org/use/lldbdap.html)、[Swift 工具链与 LLDB 的区别](https://www.swift.org/documentation/articles/zero-to-swift-nvim.html)、[Espressif JTAG 架构](https://docs.espressif.com/projects/esp-idf/en/stable/esp32/api-guides/jtag-debugging/index.html)。这些来源确定协议及工具边界；进程预算与职责划分是 Woody 的设计选择。

## 2. 分层与依赖方向

```mermaid
flowchart TB
  UI[SwiftUI Run / Debug / Devices / Problems]
  Command[Command Registry]
  Build[Build Service / Artifact Store]
  Tasks[Task Scheduler / DAG]
  Process[Process + PTY + Output Service]
  Debug[DAP Client / Debug Session]
  Device[Device + Resource Lease Service]
  Providers[Go / QuickJS Providers]
  Tools[Compiler / Build Tool / Device Tool]
  Adapters[LLDB-DAP / debugpy / Delve / Woody GDB-DAP]
  UI --> Command
  Command --> Build
  Command --> Debug
  Command --> Device
  Build --> Providers
  Build --> Tasks
  Debug --> Providers
  Debug --> Build
  Debug --> Adapters
  Tasks --> Process
  Tasks --> Device
  Process --> Tools
```

| 扩展点 | 插件交付 | 宿主负责 | 禁止的耦合 |
| --- | --- | --- | --- |
| `Command` | id、标题、上下文条件、handler | 命令面板、菜单、快捷键、参数和进度 | UI 直接拼 shell 命令 |
| `TaskProvider` | 发现任务；把 provider task 解析成 `TaskPlan` | DAG、依赖、并发、进程、输出、取消 | 每个语言重复写 runner |
| `BuildProvider` | 项目识别、targets/configurations、构建计划、产物收集 | 保存策略、本次 `buildRunId`、Artifact Store | 调试器猜 `build/a.out` |
| `DebugAdapterFactory` | adapter transport、launch 配置转换、所需资源 | DAP、断点、会话状态、调试 UI、终端反向请求 | 插件用私有 JSON 修改调试侧栏 |
| `ToolchainProvider` | 可执行文件探测、版本/架构、环境快照 | 选择和持久化、缺失提示、按需调用 | 启动时激活所有 SDK |
| `DeviceProvider` | 列举设备、身份映射、flash/monitor/debug 计划 | 热插拔状态、设备/串口/JTAG 资源租约 | 各插件独占打开同一串口 |
| `ProblemMatcher` | id、流式规则、路径/行列转换 | 去重、来源和版本、Problems 列表 | 从终端颜色猜错误级别 |

Provider ID 采用命名空间：`woody.cmake`、`woody.swiftpm`、`woody.go`、`woody.python`、`woody.typescript`、`woody.esp-idf`。Launch type 即适配器 ID：`woody.lldb`、`woody.debugpy`、`woody.delve`、`woody.esp-gdb`；未来插件注册新 ID 即可，不增加宿主语言 `switch`。

Swift 宿主应只依赖 Provider 协议、`TaskPlan`、`BuildArtifact`、DAP 标准与声明式 UI 模型。ESP-IDF 生成任务、Go bridge 处理 MI、宿主调度三者分别交付；Go bridge 由宿主直接启动，不再套一个只转包的 Go 插件进程。

## 3. 统一数据契约

### ToolchainSnapshot

每次运行冻结一份 `{ id, version, architecture, executablePaths, environment, fingerprint }`。一个 ID 是逻辑选择，例如 `esp-idf-selected`；快照包含实际路径和版本，fingerprint 覆盖工具版本、环境和有效配置。插件、构建器、语言服务器和调试器引用同一解析结果，避免“编辑器用 SDK A，构建用 SDK B”。这不要求所有工具共用一个 Python 解释器：pylsp 的受管服务环境与被分析/调试项目的解释器分别记录在同一选择上下文中。持久化工具链锁定信息的文件位置由工具链服务统一管理；本设计样例不包含本机绝对路径。

工具路径优先级与语言服务一致：工作区显式配置 → 用户显式配置 → 当前选定工具链 → 受管已安装版本 → PATH；全部失败才显示缺失。项目 venv、`xcrun` 与 SDK 安装发现用于生成“当前选定工具链”的候选，不覆盖用户显式选择。Python 调试使用选定项目解释器；Swift 解析同一工具链的 `swift`、`sourcekit-lsp`、`lldb-dap`；ESP-IDF 解析所选安装根与其 Python 环境。不会在每次敲字或切 tab 时调用版本探测。

macOS 从 Finder 启动的 app 不假设继承交互式 shell 的 PATH。首次选工具链时捕获一次显式环境：ESP-IDF 在一次短命 shell 中加载被选中的 `export.sh`，由辅助进程输出结构化环境，超时后给出诊断；后续直接使用环境快照启动工具。用户主动刷新、工具链版本/路径变化时失效，普通构建无需反复启动登录 shell。

### TaskPlan 与进程

`TaskPlan = { runId, nodes: TaskNode[], roots: TaskId[] }`；节点有 command/args/cwd/env 或待解析的 provider 请求、依赖、资源声明、展示方式。配置结构见 [tasks.schema.json](../contracts/tasks.schema.json)，示例见 [tasks.json](../contracts/examples/workspace/tasks.json)。

`runId` 由 Host 创建并在 `BuildRequest` / provider invocation context 中传入，插件返回同一值，不能各自生成另一套构建身份。节点 ID 在本次 plan 内唯一；展开 provider 子计划时 Host 使用所属配置任务 ID 作前缀，避免不同 provider 的 `configure` 等局部节点重名。未显式设置的 buildConfiguration 在 resolve 阶段归一化为 provider 的有效配置名（无此概念时为 `default`），产物记录不省略该字段。

示例是不同语言项目的配置目录，实际工作区只保留适用项；它们不假定一个目录同时包含所有示例 target。复制到 `.woody/` 时使用应用提供的 schema 关联，仓库中的相对 `$schema` 仅用于审阅时校验。通用变量包括 `${workspaceFolder}`、`${file}`、`${selectedDevice}` 与 `${artifact:<taskId>:<role>}`，在启动前一次性解析；未知变量、未选设备、同 role 多产物均显式报错，不直接传给工具。

- process task 必须将可执行文件与参数数组分开；默认不经 shell。需要 shell 时显式把 shell 写成 executable 与参数，不由宿主重新拼字符串。
- provider task 的 `providerTask` 包含 `providerId/action/target/buildConfiguration/options`；解析结果是一份冻结后的计划，不能边执行边任意补入循环依赖。
- 同一 DAG 中同 ID 只执行一次。循环/缺失依赖在任何进程启动前报错。依赖默认并行，顺序用依赖边显式表达；全局默认只允许一个重编译作业，用户可提高并发。
- 资源是 `buildDir:<canonical-path>`、`serial:<stable-device-id>`、`jtag:<probe-id>` 等逻辑键，调度器规范化后原子获取所需租约；等待时不先拿一半锁，避免交叉死锁。相同 build directory 的配置/编译/清理任务必须互斥。provider 可补充必需租约，用户遗漏声明不能绕过设备互斥。
- finite task 成功定义为 `exitCode == 0` **且** provider 后置条件满足（如目标产物存在并与本次配置匹配）；不能仅凭输出中的 “success” 判成功。
- service task 只有进入 ready 后依赖才继续。process service 通过明确 readiness 模式与超时识别；provider service 由 provider 发 ready。服务的退出、取消和 run 所有权必须保留，不能把匹配一行输出等同于进程结束。

### BuildArtifact

权威 JSON 结构见 [build-artifact.schema.json](../contracts/build-artifact.schema.json)。示意：

```json
{
  "artifactId": "run-42:app:executable",
  "buildRunId": "run-42",
  "taskId": "build.native",
  "role": "executable",
  "kind": "executable",
  "uri": "file:///workspace/build/debug/app",
  "targetTriple": "arm64-apple-macosx",
  "toolchainId": "apple-selected",
  "buildConfiguration": "debug",
  "debuggable": true,
  "metadata": { "product": "app" }
}
```

`artifactId` 只在一次 build run 中唯一；引用完整包含 `buildRunId`。Artifact Store 的 BuildRun 记录冻结实际 ToolchainSnapshot/fingerprint，不能仅比较逻辑 `toolchainId` 字符串就认为旧产物仍匹配。`role` 用于消费者查找，`kind` 表示文件性质；同一 ELF 可同时担当 firmware 与 symbols 的逻辑角色。`debuggable` 是构建器基于调试信息/配置的判断，调试器仍需验证能读符号。产物 URI 不包含文件正文，UI 不加载 ELF、map 或编译数据库到 SwiftUI 状态。

调试配置的 `${artifact:build.native:executable}` 必须解析到**本次 preLaunchTask 依赖闭包的成功产物**；若不唯一则要求配置 target/role，若缺失则停止。用户可以显式选“调试现有二进制”，此时路径来自用户配置并标为 external，绝不静默回落到上次成功产物。

## 4. 任务状态、输出与取消

```text
created → resolving → waitingDependencies → waitingResources → running
running → ready（service）→ stopping → cancelled / succeeded / failed
running → succeeded / failed / cancelling → cancelled
dependency failed → skipped（保留原因）
```

`ready` 不是终态。finite 节点失败会跳过依赖它的节点、停止该 run 独占的服务；其他独立节点可完成后统一报告失败。取消一次 launch 只取消属于该 launch 的任务及服务；共享服务使用引用计数，最后一个所有者释放才关闭。

宿主创建 process group，取消先发可协作的中断，等待约 1 秒，再 TERM，仍不退出约 2 秒后 KILL；这些是待测默认值，可由 provider 对特定工具调整。任务取消不得执行后续 flash；进行中的 flash 取消应显示“设备可能需要重新刷写”，不能记为 success。收尾必须等待子进程确认退出后释放串口/JTAG/buildDir 租约。

| 输出类型 | 传输 | UI 与资源策略 |
| --- | --- | --- |
| 编译器、CMake、Ninja | 独立 stdout/stderr pipe | 流式解码、按块解析 matcher，日志落盘；UI 只保留有界尾部 |
| `menuconfig`、交互任务、IDF monitor | PTY | 托管终端，支持输入、窗口尺寸与 ANSI；不用 CodeMirror 伪造终端 |
| DAP、LSP、插件 RPC | 协议 pipe / 显式 TCP | stdout 专属协议，stderr 进诊断输出，不经过终端解析器 |
| 调试目标标准输入输出 | DAP `runInTerminal` / 托管 PTY | DAP 控制通道与被调试程序 stdout 分离 |

Pipe 读取与日志落盘在后台；UI 输出合并为 30 Hz 以内的批次，默认内存尾部上限 2 MiB/会话、全局 8 MiB，单个会话磁盘日志上限 20 MiB 后轮转。只显示可见日志行；串口洪水不会每行触发 SwiftUI 重排。以上是设计预算，执行期需要测量是否满足。内存截断后可查看保留的磁盘日志；磁盘也轮转时显示保留范围与丢弃计数，不能把有限日志宣传为无限完整记录。Problem matcher 在 UI 截断前消费，避免因面板缓存预算漏诊断。

Problem matcher 仅处理受支持的有限多行窗口；未识别内容仍保留原始日志。LSP 与构建错误分别带 source/buildRunId，重复定位可合并展示但不覆盖来源。路径相对 task cwd 规范化，行列按 matcher 声明转换到宿主零起点 UTF-16 文档坐标；无法转换的错误只保留日志跳转。

## 5. DAP 客户端与 LLDB

### 会话时序

1. 收集配置、保存用户选择的脏文件；resolve toolchain、target 和 device；校验 preLaunchTask。
2. 调度 preLaunchTask。失败或取消则停止；成功后冻结本次 artifact refs。
3. adapter factory 返回 stdio 或 TCP transport 与 adapter 专属配置。stdio 的适配器由宿主启动；Delve 使用其原生单次 TCP DAP 服务，不能强行认为所有 DAP 都走 stdio。
4. 发送 `initialize`，等待响应并协商能力、路径形式、行列起点；随后发送 `launch`/`attach`，不阻塞等待该请求完成才配置断点。`initialized` 事件可能紧随 initialize 或 launch/attach 到达，状态机应保留已发生事件。
5. 收到 `initialized` 后发送该会话的源断点、异常设置；支持 `configurationDone` 时发送；`launch/attach` 响应与运行事件并行到达。
6. `stopped` 后按当前线程懒取 stack/scopes，展开变量才请求 children；恢复运行立即失效 frameId/variablesReference，不缓存成跨 stop 的真实值。
7. 用户停止发送 `disconnect`（是否终止目标依 launch/attach 语义）；超时再终止自有 adapter，收尾所有租约。attach 默认 detach，不杀已有目标进程。

嵌入式 launch 在 preLaunchTask 前取得整个 launch scope 的 `target-write` 设备预约，直到调试结束才释放；flash 子任务借用同 scope 的预约，另取 serial/buildDir 租约，不能在 flash 与 debug 之间留下另一会话可以刷写目标的间隙。借用租约按作用域所有权识别，不对同一独占键重复阻塞获取；独立 launch 仍互斥。

DAP 与插件 RPC 都使用 `Content-Length` + UTF-8，但 **DAP 不是 JSON-RPC 2.0**：DAP 有 `seq/type/command/request_seq`。宿主必须使用单独编解码器。DAP 行列起点在 initialize 协商；转换到编辑器统一坐标时要处理源文件路径映射与编码。原生路径/URI 只在边界转换，不把 macOS 文件 URL 原样作为 LLDB 文件路径。[DAP 官方概览](https://microsoft.github.io/debug-adapter-protocol/overview)

### LLDB 实现边界

`woody.lldb` factory 接受统一 launch schema，把 `program/cwd/args/env/stopOnEntry` 转换为 `lldb-dap` 配置；`sourceMap` 等细节放 `adapterConfig`。先使用同一工具链的 `lldb-dap`，找不到再提示配置，不能误将交互式 `lldb` 当 DAP 服务。旧名称 `lldb-vscode` 只能在显式探测可用后兼容。

默认内置调试 UI 包含：源码断点、条件断点（能力允许）、continue/pause/step/step-in/step-out、线程/栈、scopes/variables、watch、debug console、退出原因。inline values、内存/反汇编、寄存器、数据断点、reverse debug 均按 capability 展示，不能画出永远失效的按钮。Swift 变量格式化依赖匹配 Swift runtime/LLDB；Mac attach 可能需要系统的开发工具授权，这是工具链准备反馈，不额外扩展为一套权限产品。

`runInTerminal` 是 DAP 的反向请求：宿主创建托管终端、按参数数组启动目标并返回进程信息；较新 LLDB 的 `console` 与旧 `runInTerminal` 配置按探测版本选择，不能硬写新字段给所有版本。[LLDB-DAP 配置参考](https://lldb.llvm.org/use/lldbdap.html)

## 6. 内置能力矩阵

“内置”指本期产品的集成目标，以下均待实现与实机验收；语言智能由 [语言方案](05-language-services.md) 负责，本表只列构建/运行/调试。

| 项目/语言 | Build / Run Provider | Debug Adapter | 必需外部工具与边界 |
| --- | --- | --- | --- |
| C / C++ | `woody.cmake`：CMake File API / presets，Ninja 或选中生成器 | `woody.lldb`，`lldb-dap` | Xcode CLI Tools 或 LLVM；不以 CMake 文本 grep 猜最终可执行产物 |
| Swift | `woody.swiftpm`：SwiftPM 产品/targets，debug build，解析 bin path | `woody.lldb`，同 Swift 工具链 `lldb-dap` | SwiftPM CLI 项目优先；完整 Xcode scheme、签名、iOS simulator 不纳入首版 |
| Go | `woody.go`：`go list`、`go build`、`go run`；debug 显式 `-gcflags=all=-N -l` | `woody.delve`，`dlv dap` | Go + Delve；Delve 与 Go 版本兼容需工具链验证，TCP endpoint 由 adapter factory 发现 |
| Python | `woody.python`：选环境后运行/语法检查；不强制“编译” | `woody.debugpy`，所选环境的 `python -m debugpy.adapter` | 项目 Python 环境装有 debugpy；launch 和 attach 配置分开，不对每个脚本先做假的 build |
| TypeScript | `woody.typescript`：选定原生 TypeScript compiler 的 `-p tsconfig.json`；可选外部 Deno run/check | 首版不预装 TS DAP；扩展接口保留 | TypeScript 编译器是工具链，Deno 是用户选择的运行时；Deno CDP 不能当 DAP，Deno check 也不等于任意 Node 项目语义 |
| ESP-IDF C / C++ | `woody.esp-idf`：idf.py configure/build/flash/monitor/menuconfig | `woody.esp-gdb` → 自有 Go bridge → vendor GDB → OpenOCD | SDK、Python、Espressif GDB/OpenOCD、兼容 JTAG probe/板卡；Xtensa 与 RISC-V 分别验收 |

[Delve 原生 DAP](https://github.com/go-delve/delve/blob/master/Documentation/api/dap/README.md)、[debugpy](https://github.com/microsoft/debugpy)、[Swift 调试](https://docs.swift.org/latest/documentation/userdocs/debugging/)。TypeScript Go 原生移植仓库已说明迁回主仓，命令在 7.0 RC 起为 `tsc`；实现时依据锁定版本解析实际 native binary，不依赖 npm shim 或假定某个同名 `tsc` 就是原生实现。[迁移与命令说明](https://github.com/microsoft/typescript-go)

SwiftPM 为完整默认路径，SourceKit-LSP 使用其项目识别和构建上下文；普通 TaskPlan 只描述执行步骤，不等同 BSP。未来 Xcode/BSP 插件另行提供语义构建上下文，把选定 SDK/target/configuration 与 LSP 对齐；不能仅注册 `xcodebuild` 任务就宣称完整 Xcode 语义、签名或 simulator 支持。

App 内的 TypeScript 构建与 LSP 使用相同已 pin 原生发行 variant 和标准库；LSP 入口为 `tsc --lsp --stdio`。上游存在 npm 自动类型获取 hook，Woody variant 必须按 [语言服务打包策略](05-language-services.md) 禁用/替换该 callback，并在 P2 验证无 node/npm/npx 环境与子进程树。不能仅凭“Go 编译出的二进制”推导没有 Node 依赖。

TypeScript 调试的后续插件接入步骤已固定：`DebugAdapterFactory` 注册新 ID → 启动外部 Deno `--inspect-brk` → Go adapter 连接其 WebSocket CDP → 映射 script/source map/breakpoint/pause/frame/evaluate → 对宿主提供 DAP。该转换器须独立交付并验收，首版不能靠注册一份 launch.json 假称完成 TS 调试。浏览器项目也需独立 CDP 目标发现与 source map 策略。[Deno 调试协议](https://docs.deno.com/runtime/fundamentals/debugging/)

## 7. ESP-IDF 完整工作流

### 识别、选择和构建

1. 打开含 ESP-IDF `CMakeLists.txt` / `sdkconfig` 的目录，显示“ESP-IDF”项目卡；用户选择已安装 SDK。检测失败时仍保留普通文件编辑能力。
2. 从所选 `idf.py --list-targets` 发现芯片，不能内置一份永不更新的芯片列表。target 和 board 是不同维度：target 决定编译架构，board/probe configuration 决定 JTAG 连接方式。
3. 默认尊重现有 `sdkconfig`、`sdkconfig.defaults` 与构建目录。切换 target 是用户明确动作；`idf.py set-target` 会清理构建目录并重建 sdkconfig，UI 展示该实际影响，不在项目探测时执行。
4. provider 运行 `idf.py -B <selected-build-dir> reconfigure/build`，沿用 SDK 原生增量构建；不为“一键 Build”每次 `fullclean`。若 SDK 支持不同构建系统版本，以元数据为准识别，不把 CMakeLists 的某个固定写法当永久规则。
5. 读取当前 build directory 的 `project_description.json`、`flasher_args.json`、`compile_commands.json` 生成 artifacts。clangd 使用相同目录的编译数据库；reconfigure 完成后刷新，避免全部 C 文件退回错误默认参数。

`idf.py` 负责 CMake、Ninja、esptool 的协作；Woody 不重写 ESP-IDF 的构建系统。[IDF Frontend](https://docs.espressif.com/projects/esp-idf/en/stable/esp32/api-guides/tools/idf-py.html)、[Build System 元数据](https://docs.espressif.com/projects/esp-idf/en/stable/esp32/api-guides/build-system.html)

### 配置、Flash、Monitor

- `menuconfig` 在所选工具链环境与托管 PTY 中运行，结束后检测 sdkconfig 变化并 reconfigure；首版不再实现完整 Kconfig GUI。
- 设备枚举显示稳定身份（USB vendor/product/serial + 接口），保存逻辑 ID，不把 `/dev/cu.*` 名称当永久身份。物理设备与接口映射由 DeviceProvider 更新；设备缺失时等待重选，不自动换到另一块板子。
- Flash 前检查本次 build artifact 与 target/device 一致；暂停并等待原 monitor 释放串口，取得 serial 独占租约，再运行 `idf.py -p <port> flash`。idf.py 本身可能触发增量构建，整个动作仍须持有同一 buildDir 租约。
- Flash 成功才恢复用户原有 monitor；失败保留日志并显示实际退出码。Flash 不自动执行 erase-flash，不声称端口写入就等于新固件正确运行。
- Monitor 运行 `idf.py -p <port> monitor`，复用 SDK 的解码与 panic 信息；串口流按有界缓冲显示。设备拔出转换为 disconnected，终止对应会话、释放租约；重新插入可提示恢复。

### JTAG Debug

```mermaid
sequenceDiagram
  participant U as Swift Host
  participant B as Build Provider
  participant O as Espressif OpenOCD
  participant A as Go DAP↔MI Bridge
  participant G as Espressif GDB
  participant D as ESP32 Board
  U->>B: build + collect ELF/symbols/config
  B-->>U: artifacts for this buildRunId
  U->>U: acquire JTAG lease (serial if flash needed)
  U->>O: start selected board/probe config
  O-->>U: ready / discovered GDB endpoint
  U->>A: start adapter, DAP initialize/attach
  A->>G: launch vendor GDB with MI
  G->>O: remote target connection
  O->>D: JTAG halt
  A-->>U: initialized
  U->>A: setBreakpoints / configurationDone
  A->>G: MI break/continue/step
  G-->>A: async stopped / thread / variable records
  A-->>U: DAP stopped / stack / variables
```

OpenOCD 不能只看启动成功退出码：它是长运行服务，需要明确监听就绪、GDB 端口与目标连接状态。host 分配 session 端口并传给 OpenOCD，不默认永久霸占 3333；已有外部 OpenOCD 仅在显式配置 attach 时复用。OpenOCD 必须是 SDK 匹配的 Espressif 版本与 scripts，不随手用系统上游版替代。

Go bridge 最小必须实现：MI token 与 DAP request 对应、异步 `*stopped`/线程事件、`-file-exec-and-symbols`、remote connect、源码断点和删除、continue/pause/step、线程/栈、scopes/局部变量/children、evaluate、detach、退出与错误映射。`variablesReference` 生命周期按 stop generation 管理，展开才请求 GDB children；不解析 CLI 人类可读表格作为主协议。针对所选 SDK 解析生成的 gdbinit 文件，按 SDK 元数据指定顺序装载符号/路径映射/Python 扩展；这些厂商初始化步骤属于 ESP provider，不硬编码进通用 DAP UI。

| DAP 请求 / 事件 | Go bridge 对 GDB/MI 的操作与转换 |
| --- | --- |
| `attach` | `-file-exec-and-symbols` 后 `-target-select remote host:port`，加载 provider 提供的 setup；只有全部成功才声明连接建立 |
| `setBreakpoints` | 根据文件更新断点集合，`-break-insert` / `-break-delete`；GDB 尚未解析的断点回 `verified:false`，不涂成已命中 |
| `continue` / `pause` / `next` / `stepIn` / `stepOut` | `-exec-continue` / `-exec-interrupt` / `-exec-next` / `-exec-step` / `-exec-finish`；请求接受不等于已经 stop |
| `threads` / `stackTrace` / `scopes` | `-thread-info` / `-stack-list-frames` / 当前 frame 的局部变量，保留 thread/frame 映射 |
| `variables` / `evaluate` | MI variable object + children / `-data-evaluate-expression`；错误以单次请求失败返回，不终止整个会话 |
| MI `*stopped` / `*running` / thread notifications | 生成 DAP stopped/continued/thread 事件；stop generation 递增并清理过期引用 |
| `disconnect` | attach 语义走 target detach，自有 GDB 正常退出；不得将远端设备进程当本机 PID kill |

MI 的字符串转义、分片读取、token 匹配和通知与响应交错是独立 parser 的职责；不能用逐行正则把整套协议临时拼起来。[GDB/MI 官方接口](https://sourceware.org/gdb/current/onlinedocs/gdb.html/GDB_002fMI.html)

Go bridge 需要按 adapter 能力如实宣告：首版可不支持数据断点、SVD 外设视图、RTOS 感知或 reverse execution。程序基础调试与多线程/多核事件需要真实板卡覆盖，不能仅通过假 MI 文本测试宣称兼容所有 ESP 芯片。

launch 示例里的 `board/esp32-wrover-kit-3.3v.cfg` 只对应一类板卡，不作为全 ESP32 默认值；正式流程由所选板卡/探针 profile 给出匹配 scripts，并区分 Xtensa 与 RISC-V 的 GDB executable。

Espressif 当前官方 VS Code 流程是 Eclipse CDT GDB Adapter 接 GDB/OpenOCD；Woody 采用相同底层工具，但自建无 Node 的协议适配层，这是明确的实现成本。[Espressif Debug Project](https://docs.espressif.com/projects/vscode-esp-idf-extension/en/latest/debugproject.html)

GDB 上游具备 DAP（依 Python 支持），并不证明每个 Espressif GDB 发行包都启用且覆盖相同扩展。可选 native DAP factory 必须实际启动 `--interpreter=dap`、完成 initialize、验证 remote attach 和 vendor setup，之后才进入适配器支持矩阵；默认 Go MI bridge 作为确定的实现路径保留。[GDB DAP](https://sourceware.org/gdb/current/onlinedocs/gdb.html/Debug-Adapter-Protocol.html)、[GDB interpreter 条件](https://www.sourceware.org/gdb/current/onlinedocs/gdb.html/Interpreters.html)

### 资源冲突规则

| 动作组合 | 规则 |
| --- | --- |
| Build + 同目录 reconfigure/menuconfig/set-target | 互斥；后一个进入 waitingResources |
| Monitor + Flash | 同一 serial 租约互斥，先正常停 monitor，再 flash，结束按用户意图恢复 |
| Debug + 同一 JTAG probe 的另一会话 | 互斥，不抢占另一会话 |
| Debug + 同板 Flash | 整个 debug 会话持有目标写入租约；先终止/脱离 Debug 再 Flash |
| Debug + UART Monitor | 只有设备声明独立接口且无 reset/boot 冲突才允许；其余排队，UI 解释被哪个会话占用 |
| 设备拔出 / adapter 崩溃 | 会话失败收尾；等待自有进程退出后释放，避免僵尸 OpenOCD 占用接口 |

设备级 `target-write:<device-id>` 与串口/JTAG 接口租约共同保证上述规则；不靠“端口打开失败再重试”充当并发策略。

## 8. 新语言如何接入

以未来 Rust/Cargo 为例：插件声明 `Cargo.toml` 激活 → ToolchainProvider 找 cargo/rustc → BuildProvider 调 cargo JSON 输出得到 executable/debug info → 注册 task 与 artifact → 复用 `woody.lldb` 或提供另一个 DAP factory。SwiftUI、任务调度器、CodeMirror bridge 都不需要增加 Rust 专属逻辑。需要新设备时再提供 DeviceProvider，不修改 BuildArtifact 的基础结构；厂商信息放 metadata 的命名空间键。

新语言只有 LSP 时可以只交付 language provider；解释型语言不必虚构 build；已自带 DAP 的工具可直接注册 transport；只有私有调试协议的工具由独立 adapter 转为 DAP。这些扩展点独立激活，不能因为安装主题就启动编译服务。

## 9. 实施顺序与验收证据

| 顺序 | 实施内容 | 有意义的验收证据 |
| --- | --- | --- |
| A | 通用 Process/PTY、DAG、取消、日志和 Artifact Store | CMake 小工程一次 clean/incremental build；失败不 launch；取消后无残留子进程；输出洪水下编辑仍流畅 |
| B | DAP client + LLDB，SwiftPM/CMake providers | macOS C/C++ 与 Swift 各一个真实程序，断点/单步/变量/输入/退出；Swift 工具链 mismatch 能定位 |
| C | Go/Delve 与 Python/debugpy providers | Go/项目虚拟环境 Python 各走真实 launch/attach；TCP端口清理、断开语义与变量生命周期正确 |
| D | ESP-IDF configure/build/flash/monitor/menuconfig | 已选 SDK 下从工程识别至固件输出、真实 Flash 与串口日志；拔线和端口冲突可恢复 |
| E | Go MI bridge + ESP Debug | 至少一块 Xtensa ESP32 与一块 RISC-V ESP32，记录芯片、探针、SDK/GDB/OpenOCD版本、断点/单步/变量/多线程结果 |
| F | TS native build/run 与扩展路径验证 | 锁定原生 TypeScript binary 的真实 build；可选 Deno 运行；CDP adapter 未交付时 UI 明确不提供已集成调试 |

验收运行按阶段集中做集成冒烟和内存/帧时间采样，不用反复运行不相关单测代替真实 toolchain 与板卡验证。schema 校验只证明配置结构一致；模拟 DAP/MI 只证明状态机局部行为，均不等于以上工具和硬件验收。

设计阶段仍需实现的成本是清楚的：通用托管终端、DAP 客户端、ESP Go MI adapter、工具链发现和真实硬件兼容矩阵；不能把现有 VS Code extension 配置文件当这些模块的替身。
