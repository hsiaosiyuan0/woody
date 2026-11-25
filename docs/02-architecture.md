# Woody 技术架构

状态：架构设计基线；已实现 App，具体取舍与运行证据见 [实施记录](07-delivery-plan.md)。查证日期：2026-11-25。本文中的结构、容量和时序是实现约束，性能数字是待验证目标。

## 1. 选定方案

首发 macOS 14+、Apple Silicon。Swift 6 + AppKit 构建窗口、系统菜单、原生文件对话框和进程宿主，SwiftUI 仅承载稳定 WebView。工具栏、文件树、标签页、设置及底部面板使用同一个 WKWebView 中的 Web 工作区；代码区域使用 CodeMirror 6。一个工作区窗口一个 WKWebView，最多同时显示两个 EditorView；标签数量不增加 WebView 数量。

宿主使用 Swift 实现文档镜像、进程管理、LSP、DAP、任务图和配置。插件只提供策略、语言/工具元数据和扩展功能：轻量逻辑运行在按需启动的 QuickJS helper，Go 插件以 stdio sidecar 工作。主题、快捷键和纯声明贡献不启动插件进程。构建器、语言服务器和 debug adapter 由宿主直接管理，不经多层插件转发字节流。

没有 Electron、Node.js extension host、常驻本地 HTTP 服务、React 编辑器外壳或每标签一个浏览器。CodeMirror 的发布资产预编译为本地 ESM，开发时用 Bun 与锁文件打包；Bun 不进入最终 App。QuickJS 是插件运行时，WebKit 的 JavaScriptCore 是编辑器脚本运行时，两者不混用。

## 2. 组件与依赖

```mermaid
flowchart TB
  User[键盘 / 指针 / IME] --> Native[AppKit 窗口 / 系统菜单 / 文件对话框]
  User --> Surface[单个 WKWebView / 窗口\nWeb 工作区 · CodeMirror 6 · xterm.js]
  Native <--> Commands[CommandRegistry / ContextKeyService]
  Surface <-->|有版本的增量消息| Bridge[EditorBridge]
  Bridge <--> Docs[DocumentService\n增量镜像 · recovery · 文件保存]
  Native --> Workspace[WorkspaceService / Settings / ThemeService]
  Commands --> Host[原生服务与扩展注册表]
  Host --> LSP[LSP Client + LanguageServiceManager]
  Host --> Task[TaskGraph / BuildService]
  Host --> Debug[DebugService / DAP Client]
  Host <--> Extensions[ExtensionManager]
  Extensions <--> QJS[按需 QuickJS helper\napp 级单进程]
  Extensions <--> Go[按需 Go plugin sidecars]
  LSP <--> Servers[clangd / sourcekit-lsp / pylsp / gopls / 原生 TS]
  Task --> Tools[CMake / SwiftPM / Go / Python / ESP-IDF]
  Debug <--> Adapters[lldb-dap / dlv / debugpy / Woody GDB-MI adapter]
  Adapters --> Targets[本机程序 / Espressif GDB + OpenOCD + ESP32]
```

| 模块 | 持有状态与职责 | 不承担的工作 |
|---|---|---|
| AppShell | 窗口、native panels、焦点、菜单、工作区摘要 | 不持有逐键变化的全文 String |
| EditorSurface | CM 文本状态、选择、undo、语法、可视装饰 | 不操作磁盘或启动编译器 |
| EditorBridge | epoch/version、批处理、ACK、重同步 | 不执行插件业务或解析 LSP |
| DocumentService | 增量文本镜像、行索引、dirty、保存、恢复、外部文件变更 | 不每次输入发布 SwiftUI 全树更新 |
| ProcessSupervisor | stdio/PTY、环境、退出、取消、进程归属和资源统计 | 不理解某种语言的编译参数 |
| LanguageServiceManager | server 发现、LSP session、能力、版本与缓存 | 不内置编译器或自行建立第二套符号索引 |
| Task/BuildService | DAG、资源锁、输出、诊断、带来源的构建产物 | 不把编译命令写入视图 |
| DebugService | DAP 会话、断点、变量树、堆栈、控制台 | 不写 LLDB API 或 Xtensa 寄存器逻辑 |
| ExtensionManager | 贡献注册、activation、disposal、QuickJS/Go 路由 | 不为声明主题启动 runtime |

SwiftUI observable 状态按 WorkspaceSummary / PaneChrome / TaskSummary 等拆分。文档缓冲区、语言请求队列和日志 ring buffer 不是全局 `@Published String`。`NSViewRepresentable` 的 Coordinator 持有稳定 WKWebView，SwiftUI `body` 或切换标签不得重新创建它。

## 3. 文档所有权与增量同步

### 3.1 单一编辑序列，两个有用途的文本副本

一个文件对应一个 DocumentID。以文件身份与规范路径去重，保留用户打开时的显示路径；同一文件两栏打开也只有一个版本序列。文档为未打开路径、符号链接、大小写路径映射维护 URI 与本地路径转换。

首版每个workspace只开一个窗口，再次打开同一workspace激活已有窗口。不同workspace可并行；重叠目录下同一文件若已在另一窗口编辑，打开动作聚焦其owner窗口，不建立跨WK的第二个writer。DocumentService持有DocumentID→ownerWindow/epoch映射。跨窗口同buffer协同编辑是另行设计的扩展，不能把同窗口双pane同步机制直接当作跨进程同步。

活跃文档的文本提交顺序由 WebContent 中的 DocSession 决定：本地输入、undo/redo、格式化、rename 和外部应用编辑都成为 CM transaction。Swift DocumentService 维护可滞后一个短批次的增量镜像，用于 LSP、文件保存和 recovery。镜像只在 version 连续时接受变更。两侧文本各一份是跨进程方案的实际成本；不声称零拷贝，也不额外保留第三份全文 JSON/SwiftUI String。

Swift 镜像采用可增量更新的 piece tree / rope 与 UTF-16 行长度索引；落盘从快照迭代 chunk 编码，不每键构造整份 NSString。大块插入仍会产生序列化/解码的暂态副本，必须进入性能测量。

文档生命周期：

```text
cold native snapshot → opening(handshake + seed) → hot DocSession
hot visible ↔ hot hidden → checkpointed cold
renderer terminated → native recovery snapshot → new editorEpoch → reopening
hot/cold dirty → save barrier → atomic file replace → savedVersion
```

cold 文档由磁盘 checkpoint / 原文件引用和小型元数据描述，两侧都释放常驻全文与parse state；需要时从磁盘载入。降冷时对该文档didClose，语言功能待恢复hot再didOpen。恢复为 hot 必须完成一次所有权交接，不能两个编辑序列同时写。文件保存/恢复元数据仍由宿主管理。

### 3.2 Wire 约定

WK bridge 使用结构化对象与 `WKScriptMessageHandler` / `callAsyncJavaScript(arguments:)`，不将用户文本拼接为 JavaScript 源码。桥接信封见 [协议](../contracts/editor-bridge.md)。插件、LSP 使用 stdio framing；WK bridge 不是 Content-Length 字节流。

- offset、selection 和 LSP 初始位置统一为 UTF-16 code unit；不是 Swift Character 索引。`🙂` 占两个 code unit。
- 文本内存统一 LF；保留原文件 BOM、编码和换行风格元数据。读取 CRLF 时规范化，保存按文件设置恢复；混合换行在界面明确显示规范化结果。
- 每个 DocSession 有 `editorEpoch`、`documentId`、单调 `version`；每个事务包含 `baseVersion`。重启后的旧消息不可写入新状态。
- 一个 transaction 的 change ranges 全部相对该事务的旧文档，按 from 递增且不重叠；批次内每个事务保留自己的 baseVersion，不把不同坐标基准直接拼接。
- 每个 original transaction 只增一次 version、只发一份文档变更；分栏转发与 native ACK 不再生成原始变更。
- selection/scroll/cursor 等可丢弃摘要与文档变更分队列，不能用 coalescing 丢掉文字。

每 16–32ms 或累计 64KiB（先到者）投递变更批次；用户输入到 CM 绘制不等待宿主、磁盘、LSP 或插件 ACK。打开/大 paste 的文本以 256KiB 传输 chunk 初始化，完成后一次提交版本；这是分块传输，不冒充 CM 的按需磁盘分页。

### 3.3 保存与 native 发起的编辑

```mermaid
sequenceDiagram
  participant E as CodeMirror DocSession
  participant B as EditorBridge
  participant D as DocumentService
  participant F as File
  E->>E: transaction v41 → v42（立即绘制）
  E->>B: changes(base=41, version=42)
  B->>D: 连续版本校验 / 增量应用
  D-->>E: ack(version=42)
  E->>B: saveBarrier(version=42)（先flush）
  B->>D: 等mirror追上42，冻结不可变快照
  D->>F: 写临时文件 + atomic replace
  D-->>E: saved(version=42)
  Note over E,D: 若此时已到43，仍显示dirty
```

native 发起格式化 / WorkspaceEdit：先以当前文档版本请求 `applyEdits(expectedVersion)`；DocSession 对比版本，成功才成为 transaction。版本过时则拒绝并重新请求/提示，不覆盖新输入。跨文件 rename 先检查全部文件版本与文件状态，再取得短时 document edit lease，批量应用并生成统一 undo group；读写出错时回滚已应用部分并保留可审查失败列表。这个短 barrier 仅发生于批量操作，不进入普通逐键路径。

### 3.4 两栏与 undo

DocSession 持有一条 canonical history；pane 的 selection / scroll 独立。采用 CM 官方 split view 的同步原则，但由 DocSession 封装：从任一 pane 发起的编辑先进入 canonical transaction，其他 pane 接收带同步 annotation 的变化并映射自己的 selection，不向外 echo、不再次写 history。任何 pane 的 undo/redo 都操作 canonical history。不同视图可能仍持有独立的语言/布局状态，不能把共享 Text 宣传成所有状态零开销。[CM 官方分栏示例](https://codemirror.net/examples/split/)

热隐藏文档缓存默认最多 20 个、总文本 32MiB，先到者触发 clean LRU 降冷。可见文档单独计入 footprint；文档大于热预算时仅保留当前可见文档，不为限制预算驱逐正在编辑的文本。dirty 文档只有在 recovery checkpoint durable ACK 后才能降冷。冷状态保留文本、selection、scroll 和有上限的序列化 undo；若 history 超过每文档 4MiB 或全局 16MiB，先压缩旧 history，确需截断时保留最近组并显示一次提示。当前活跃文档 history 预算另计并同样设置上限。不能悄悄丢弃未保存内容。

## 4. 文件系统、恢复和工程状态

- 后台文件操作使用专用 actor / utility 队列；FSEvents 统一监听每个工作区，不每个 tab 轮询磁盘。事件只失效所涉目录和文件缓存。
- 文件树按展开目录枚举，行虚拟化；搜索复用命令行工具或流式 native 扫描，批量送入结果面板。`.git`、构建产物和依赖目录默认不遍历搜索，可在配置中调整。语言服务器的 watch 统一注册到 FileWatchService，避免重复 watcher。
- recovery 以 workspace/document 标识写 app support 下的增量日志，空闲 250ms 合并、最长 1s 强制 checkpoint；关闭窗口/降冷前要求 durable ACK。只用于内容恢复，不做分布式同步或数据库平台。
- 外部修改：clean 文档经版本核对刷新；dirty 文档提示“保留编辑 / 重新载入 / 对比”，不自动覆盖。文件删除保留当前 buffer 并提示另存为。
- 存储用户配置、工作区配置、session UI 状态和 recovery 分开；工作区可分享的 `.woody/*.json` 不携带日志、PID 或机器绝对路径。
- 不做 autosave 静默覆盖作为首版默认；用户可选择 afterDelay，构建前保存 modified files 的行为显式设置。

## 5. 主题、语法与快捷键

ThemeService 加载一个 token source，生成 native NSColor/SwiftUI Color 与 CM `EditorView.theme` / `HighlightStyle`。切换通过 Compartment.reconfigure 更新，不重建 EditorView、不重载页面。默认 One Dark Pro，语义 token 叠加基础 Lezer/StreamLanguage 语法，不硬编码颜色在业务视图。精确来源、tokens 和布局见 [界面设计](design/README.md)。

快捷键由单一 CommandRegistry + ContextKeyService 解析，AppKit 菜单、命令面板和 CM keymap 是同一命令的入口。context 在本地镜像到 editor 以立即决策；IME composition、原生输入框、弹窗和 editor 使用明确焦点域。不逐键 RPC 询问插件。冲突规则、when 表达式和 chord 取消见 [插件平台](03-plugin-platform.md)。

语言 grammar、主题和 editor features 作为可替换 CM Compartment 加载。普通 QuickJS/Go 插件通过 Host API 发布 decorations、completion 或命令；它们不能把 runtime 的对象/闭包跨进程当 CM Extension 执行。定制 parser / CM ViewPlugin 由维护者随 App 打包为本地 browser ESM，作为引擎模块按需加载；首版第三方插件不安装浏览器执行代码，详细契约在插件平台。新语言仍可通过同一 Host API 接入 LSP/build/debug，没有内置 grammar 时使用普通文本与语义着色。这样保留 CM6 扩展能力，同时保持用户插件只有 Go/QuickJS 两条运行路径。

## 6. 线程、进程与资源策略

`MainActor` 只更新 native UI 和发起 WK API；WK 页面自身事件循环处理输入和绘制。DocumentActor、ProcessSupervisor、LSP session、TaskScheduler 等隔离有序状态，I/O 使用异步管道。CPU 密集解析不放进 SwiftUI body；不能把阻塞工作仅标成 `async` 就认为它不在主线程。

| 资源 | 创建时机 | 复用键 / 回收 |
|---|---|---|
| WKWebView | 第一次显示工作区编辑区域 | 每窗口 1 个；关闭窗口释放 handler/coordinator |
| QuickJS helper | 首个逻辑插件激活 | app 级 1 个；空闲 60s 退出 |
| QuickJS runtime | 插件在 workspace 激活 | workspaceId + pluginId；deactivate 释放 |
| Go plugin sidecar | 该 Go 插件激活 | workspaceId + pluginId；无活跃贡献与任务后退出 |
| LSP | 打开该语言首个文件 | workspaceRoot + server + toolchain + settings fingerprint |
| debugger / OpenOCD | 用户开始 debug | session / device；结束后等退出再释放资源锁 |
| 编译工具 | 用户 build / 必要 configure | runId；任务完成回收，watch task 需用户显式选择 |

一个 WKWebView 不等于系统只有一个进程；WebContent、GPU/Networking 和 Swift SourceKit XPC 等进程存在系统调度与共享，内存测量不能只看 Woody 主 PID。[Apple WKWebView](https://developer.apple.com/documentation/webkit/wkwebview)

输出用有字节/行数上限的 ring buffer，磁盘日志按上限轮转并显示保留范围；native 面板最多 30Hz 批量刷新，不能每行一次 SwiftUI diff。debug 变量树分页/按展开请求，禁止 stop 时递归展开整个 heap。LSP 与 grammar 按需启用、后台索引并发受限，见 [语言服务](05-language-services.md) 和 [性能计划](06-performance-plan.md)。

终端使用同一 WKWebView 内的 xterm.js，按需启动工作区登录 zsh。shell、交互任务、运行目标、调试目标和串口拥有独立会话与有界 scrollback，构建与调试器日志另行分通道；串口监视入口仅在 ESP 工程显示。原生 TaskProcess 创建 session / PTY，通过立即 exec 的微型 C host 在 Darwin 上附着 controlling terminal，处理有序 stdin、resize、信号和进程清理。切换工作区会终止旧进程、清空终端会话，并拒绝旧任务迟到的输出。终端出现不创建第二个 WKWebView。

## 7. 错误与恢复路径

| 事件 | 行为 |
|---|---|
| Bridge version gap | 保留 CM 编辑状态，暂停依赖镜像的保存/语言编辑；请求缺失 batch，无法补齐则从当前 CM 快照重同步，完成后恢复 |
| ACK 堆积 | 256KiB 开始优先排文本/降频装饰；1MiB 或 1s 显示同步中；不丢文字。待发日志上限 8MiB，极端持续阻塞时短暂进入只读并提供导出当前缓冲区，避免无限占用 |
| WebContent 被终止 | 从最近 durable native checkpoint + 已接收增量恢复并重建 epoch；最后尚未跨 bridge 的输入可能丢失，窗口提示恢复位置，不能宣称绝对零丢失 |
| LSP / 插件崩溃 | 文档继续可编辑；状态栏提示，指数退避最多 3 次/5min 后停自动重启，用户可手动重启；重建贡献和 didOpen，不循环拉起 |
| 构建 / 调试失败 | 保存 exit code / stderr，失败任务不产出可调试 artifact；释放进程和 device lease，具体行为见构建方案 |
| 内存 pressure | 先清可重建结果、cold clean docs、闲置runtime/server；不强杀正在编辑的 doc 或正在刷写设备的过程 |

基本边界只包含本地插件的进程生命周期、参数化进程启动和版本正确性。本阶段不引入复杂权限中心、远程多租户隔离、容器沙箱或 marketplace 认证体系。

## 8. 源码落位（后续实现目录，不是已存在代码）

```text
App/WoodyApp/                    SwiftUI scenes / AppKit bridges
Packages/WoodyCore/              workspace / documents / commands / config
Packages/WoodyEditorBridge/      WK surface / bridge / asset loader
Packages/WoodyProcesses/         process / PTY / FSEvents / stats
Packages/WoodyLanguage/          LSP client / lifecycle / adapters
Packages/WoodyTasks/             task graph / artifacts / problem matchers
Packages/WoodyDebug/             DAP / breakpoints / native panels
Packages/WoodyExtensions/        contributions / RPC / activation
Editor/                         CM6 browser ESM source / Bun lock
Runtimes/QuickJSHost/            Swift helper + C QuickJS shim / bounded scheduler
SDK/Go/   SDK/QuickJS/           versioned host API
Extensions/builtin/             language / build / debug / ESP-IDF packages
Adapters/GDBMI/                  Go DAP ↔ MI adapter
```

先用 Swift Package 拆边界，App 最后通过 Xcode 项目打包签名。设计阶段不放空 Package.swift 或不可运行的主入口，避免读者把文件存在误认为 App 能启动。后续依赖锁定 CM6/Lezer、QuickJS 源码与插件 SDK 协议版本；工具链 lock 独立于 App 版本。

## 9. 依据与需原型证明的部分

CM 的 immutable state / transaction 与 viewport 机制支持本方案，但虚拟化的是 DOM，不是磁盘文本：文件内容、语法树和 history 仍占内存；超长行也会增加布局成本。[CM 系统指南](https://codemirror.net/docs/guide/)

WK 可通过带参数的异步调用和 script message 双向通信。本方案的 batch、版本和恢复规则是 Woody 自己的协议，Apple API 不替我们保证消息可靠性。[Apple API 头文件](https://github.com/WebKit/WebKit/blob/main/Source/WebKit/UIProcess/API/Cocoa/WKWebView.h)

最先做 P0 可运行原型，证明 WebKit 原生文字效果、IME、两栏 undo、增量桥和 memory footprint。若一个 WKWebView 多 pane 的布局/焦点或 footprint 不达标，先定位字体/装饰/缓存/布局等原因；修改进程模型需要重新做取舍记录，不能在未测量时承诺接近原生 TextView 的资源占用。
