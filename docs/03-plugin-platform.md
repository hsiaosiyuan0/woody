# 插件平台与运行时设计

状态：插件设计基线；Go / QuickJS 已实现，实际 API 与生命周期见 SDK、示例和 [实施记录](07-delivery-plan.md)。本文定义 Woody 的插件边界和协议；所有资源数值是待验证的预算，不是实测结果。Build/Debug 的任务与产物模型见 [编译与调试设计](04-build-debug-embedded.md)，语言服务见 [LSP 设计](05-language-services.md)，测量口径见 [性能计划](06-performance-plan.md)。

## 1. 决策

Woody 接收三种插件包：纯声明包、QuickJS 插件、Go 可执行插件。插件 API 相同；插件不依赖 VS Code Extension API，也不直接进入编辑器的 DOM。

| 形式 | 用途 | 激活成本 | 交付内容 |
| --- | --- | --- | --- |
| `declarative` | 主题、快捷键、菜单、设置默认值、语言映射 | 只读 manifest；不启动执行进程 | JSON、主题资源 |
| `quickjs` | 工程识别、命令、任务计划、配置转换、原生面板数据 | 首个需要执行的命令到来时启动共享 helper | 标准 ES module `.mjs`；可包含已编译为 JS 的代码 |
| `go` | CPU 密集分析、已有 Go 库接入、长期处理大数据 | 每个 workspace/plugin 实例一个按需 sidecar | 对应 `darwin-arm64`、`darwin-x86_64` 的 Mach-O 可执行文件 |

默认内置集成尽量采用声明包和共享 QuickJS helper。`clangd`、`sourcekit-lsp`、`gopls`、DAP adapter、OpenOCD 本身是 Host ProcessSupervisor 管理的工具，不因为注册它们再常驻一个 Go 插件。Go 只是插件的可选实现语言，不是所有功能都要经过的服务层。

不采用 Go `buildmode=plugin`：官方说明其不能卸载，且宿主和插件需要匹配工具链及依赖版本；这些限制不适合作为可独立更新的扩展 ABI。Go 插件经进程协议与 Swift 交互，SDK 更新不会要求宿主使用 Go 构建。[Go plugin 文档](https://pkg.go.dev/plugin)

**无 Node 运行时**：应用、插件宿主、内置 TS 语言服务及内置调试链均不得启动 Node/Electron。用户显式运行项目自己的构建命令属于工程工具链，由任务面板显示真实命令；不把这种任务执行伪装为编辑器自身依赖。

## 2. 进程、实例与资源归属

```mermaid
flowchart LR
    Host[Swift Host\nregistries / documents / process supervisor]
    Meta[Installed manifests\nno executable activation]
    Q[One app-wide QuickJS helper]
    R1[Workspace A / Plugin X\nJSRuntime]
    R2[Workspace B / Plugin X\nJSRuntime]
    G[Workspace A / Go plugin Y\nsidecar]
    Tools[LSP / DAP / build / device tools\nowned directly by Host]
    Meta --> Host
    Host <-->|Wood RPC| Q
    Q --> R1
    Q --> R2
    Host <-->|Wood RPC| G
    Host --> Tools
```

- `PluginPackage` 是磁盘上的插件版本；`PluginInstance = packageId + workspaceId + generation`。首版每个workspace只有一个窗口，再打开会聚焦原窗；不同workspace按需创建独立实例，同一实例的并发激活请求合并。
- QuickJS helper 是应用级的一个辅助进程；每个活跃实例有独立 `JSRuntime` 和 `JSContext`。各 runtime 使用串行执行队列，由有限的调度线程轮转；同一个 runtime 永不并发进入，不按插件无限创建线程。
- 一个插件只能保留自身数据和必要的 Host handle。文本、语言服务连接、任务、终端和设备资源由 Host 统一持有；插件卸载不会遗留无法找到的工具子进程。
- QuickJS 目标预算为每实例 JS heap 16 MiB soft / 32 MiB hard，可按插件配置；helper 基础目标 ≤48 MiB，另计活跃插件数据。这个预算不涵盖 OS 映射、Host 消息缓冲和 LSP。无实例及未完成请求持续 60 秒后退出 helper。
- Go sidecar 的 `GOMEMLIMIT` 可设默认软目标，但不作为硬 RSS 限制。内存页、工具输出和进程数计入资源面板；空闲且无资源 lease 的实例也在 60 秒后退出。
- 展示每个插件的激活时间、累计执行时间、JS heap/进程 footprint、注册项和最近错误。纯声明主题必须一直为零执行进程。

QuickJS 的 runtime 是独立 heap，同一 runtime 不支持多线程；官方 C API 提供分配上限与执行中断钩子。这些能力用于控制内存、长任务和关闭行为，不能把引擎公布的 hello-world 尺寸当作 Woody 的内存结果。[QuickJS C API](https://bellard.org/quickjs/quickjs.html#Runtime-and-contexts)

## 3. 包结构与声明贡献

```text
acme.productivity/
  woody-plugin.json          # 插件入口，见 JSON Schema
  main.mjs                   # QuickJS 包才有
  themes/my-theme.json       # 可选，纯数据
  resources/                 # 可选

acme.ninja/
  woody-plugin.json
  bin/darwin-arm64/plugin    # Go 包按当前机器架构选择
  bin/darwin-x86_64/plugin
```

Manifest 的可执行路径均相对插件包。`id` 采用 `publisher.name`，命令/视图/provider 使用插件前缀，例如 `acme.ninja.build`。`woody.*` 留给内置贡献。`version` 为 SemVer；`engines.woody` 是产品兼容范围，`apiVersion` 是 Host API 协议主次版本，二者分别检查。

贡献分类：

| Manifest 字段 | Host 登记内容 | 加载 manifest 时是否执行插件 |
| --- | --- | --- |
| `commands`、`keybindings`、`menus` | 命令元数据、绑定、菜单位置 | 否；执行命令才激活 |
| `themes` | 主题 JSON 路径与暗/亮类型 | 否 |
| `languages` | languageId、扩展名、文件名、语法模块标识 | 否 |
| `languageServers` | LSP provider 元数据、语言选择器、toolchainId | 否；需要文件语义功能才解析/启动 |
| `taskProviders`、`buildProviders` | 任务/构建 provider 标识、actions | 否 |
| `debugAdapters` | DAP type 标识、显示名、配置 Schema | 否 |
| `toolchains` | 工具链标识、所需工具名 | 否；按工作区需要探测 |
| `deviceProviders` | 设备 provider 标识、支持的接口类型和 actions | 否；列举设备时才激活对应 handler |
| `problemMatchers` | 日志匹配器标识、外部规则路径或有界内联规则 | 否；由 Host 流式解释规则，不需要插件逐行回调 |
| `views` | tree/list/detail 原生视图定义 | 否；展开视图后拉取数据 |
| `configuration` | 设置项类型、默认值、说明和作用域 | 否 |

Manifest 声明和运行时 handler 注册是两步：声明使 UI 能显示菜单；激活后 `register*` 提供执行入口。Host 检查所有动态注册项的 owner、id 与声明一致，返回 `Registration` handle。缺失 handler 时明确显示“插件未能激活”，不静默成功。纯声明类型只允许静态可解释贡献；不能声明需要 callback 的命令或 provider。

Schema 见 [plugin-manifest.schema.json](../contracts/plugin-manifest.schema.json)。其中任意 JSON Schema 子文档允许插件定义配置结构；跨文件资源是否存在、id 前缀和重复冲突属于加载器的语义校验，JSON Schema 本身不证明插件可运行。示例包见 [contracts/examples/plugins](../contracts/examples/plugins/README.md)。

## 4. 激活、退出与错误恢复

```text
discovered → indexed → inactive → activating → active → deactivating → inactive
                                  └─ error ─→ failed ── retry ─→ activating
                                          active ─ crash ─→ failed
```

1. 安装或更新后只索引 manifest，不启动插件；按 id/version 保存索引缓存。
2. 激活条件支持 `command`、`language`、`workspaceContains`、`view`、`provider`。`workspaceContains` 只做有排除规则的浅层工程标识匹配，不为了插件启动递归扫描整个仓库。所有条件为 OR，同一实例的并发触发合并为一个 activation promise。
3. 宿主创建 generation，执行初始化握手，再调用 `plugin/activate`，参数包含本次触发事件和按需配置快照。激活中允许注册 handler，不允许同步反向等待主线程 UI。
4. 关闭工作区、禁用/更新插件或回收空闲实例时：先停止接收新任务，发送取消，调用 `plugin/deactivate`；随后 Host 清理 owner 下的 registration、订阅、定时器、观察者和 resource lease。默认退出宽限期 2 秒，可配置；工具链任务是否继续由 TaskService 显式转移所有权。
5. 崩溃后先使所有 pending RPC 返回 `PluginUnavailable`，撤销旧 generation 的 handler，保留声明元数据。helper 崩溃影响其中所有 JS 实例，但不影响已由 Host 接管的 build 或 LSP。
6. 仅幂等的激活和元数据查询允许有界重试；构建、flash、写文件、debug launch 不自动重放。连续失败三次/五分钟后停止自动激活，在插件面板提供“重启”和日志。
7. 更新在实例退出后切换包目录；不热替换正在执行的 module。旧 generation 的结果全部忽略。文档更改也要检查 document version，不能只检查插件仍在线。

## 5. Wood RPC 1.0

这是 Woody 自己的 Host–plugin 协议，使用 JSON-RPC 2.0 结构；不冒充 LSP 或 DAP。QuickJS helper 与 Go sidecar 使用同一种 wire protocol。Swift Host 始终发起握手，之后双方都可以发起 request。本文 `protocolVersion: "1.0"` 与 manifest `apiVersion: "1.0"` 表示同一插件 Host API 的主次版本；[EditorBridge](../contracts/editor-bridge.md) 的整数 `protocolVersion: 1` 是独立演进的 WebKit 编辑器桥协议，不可直接比较或共用 decoder。[JSON-RPC 2.0 规范](https://www.jsonrpc.org/specification)

### 5.1 传输与基本值

- stdio 二进制管道，每条消息为 `Content-Length: <n>\r\n\r\n<UTF-8 JSON>`；`n` 是 JSON body 的 UTF-8 **字节数**，不是字符数。不依赖一行一消息；读取器必须处理半包和多个粘连包。
- stdout 只承载协议；stderr 进入日志。对象 key 的大小写有意义。JSON-RPC 不规定 framing，此处 Content-Length 是 Woody 的额外传输约定。
- request id 用字符串 `h:<counter>` / `p:<counter>` 区分方向，单连接不复用，notification 没有 id。响应必须且只能包含 `result`、`error` 之一。
- URI 为标准 UTF-8 JSON 字符串；文档位置统一零基行、零基 UTF-16 code unit 列。`TextRange` 半开；文件字节长度另用 `byteLength`。Go 代码不能把 rune index 当 UTF-16 列。
- 实例相关消息包含 `instanceId`、`generation`、`workspaceId`。文档读写还带 `uri`、`version`。单个正常 RPC body 目标不超过 1 MiB；大文本和日志走分页/流式通道，例外快照必须显式申请，不能把全 workspace 发给插件。

### 5.2 握手与生命周期

```json
{
  "jsonrpc": "2.0",
  "id": "h:1",
  "method": "host/initialize",
  "params": {
    "protocolVersion": "1.0",
    "hostVersion": "0.1.0",
    "connectionId": "connection-17",
    "positionEncoding": "utf-16",
    "capabilities": ["commands", "documents", "tasks", "buildProviders", "debugAdapters", "views", "workbench"],
    "limits": {"maxMessageBytes": 1048576, "maxInFlight": 16}
  }
}
```

对端响应 `protocolVersion`、`runtimeKind`、实际支持的 capabilities。主版本不一致时拒绝激活；同主版本只用双方共有能力，缺少必需能力显示兼容性原因。收到握手响应后 Host 发 `host/initialized` notification，再发送实例级 `plugin/activate`。helper 连接初始化一次，可以挂载多个实例；Go 连接只挂载其自己的实例。

请求参数中可带 `context = {instanceId,generation,workspaceId,operationId}`。`operationId` 串联一次命令、计划、任务和调试，不改变 JSON-RPC request id 的匹配语义。取消用 `$/cancelRequest` notification、参数 `{id}`；收到取消的一方尽快中止并返回取消错误，完成与取消竞态允许只有一个最终响应。

| 代码 | 含义 | 调用方处理 |
| --- | --- | --- |
| JSON-RPC 标准错误 | parse/invalid request/method not found/invalid params/internal error | 展示简明错误并记录上下文 |
| `-32800` | RequestCancelled | 用户主动取消时不弹错误 toast |
| `-32010` | PluginUnavailable | 显示重启插件入口 |
| `-32011` | StaleGenerationOrDocument | 丢弃结果；需要时重新读取快照 |
| `-32012` | ResourceLimit | 提供资源面板和设置入口 |

`error.data` 可包含 `operationId`、`pluginId` 和结构化原因，不携带整份源文件。控制类 request 默认 10 秒 deadline；构建/下载/flash 的长操作返回 operation handle，通过进度通知结束，不套用控制 RPC 的短超时。Host 与插件分别维护有界 in-flight 队列；饱和时拒绝或等待有界队列，不无穷缓存。

### 5.3 回调如何过进程

注册 callback 时，SDK 保留本地闭包并生成 `handlerId`，经 `host/register` 传 `{kind,id,handlerId,metadata}`；Host 返回 `registrationId`。调用时 Host 发 `plugin/invoke`，包含 handlerId、arguments、context、deadline；返回值是普通 JSON。取消、disposed、generation 不匹配时 SDK 不得再次执行闭包。卸载用 `host/unregister`，dispose 幂等。双方不会传函数、Swift 对象指针或 JSValue 跨进程。

## 6. 两种 SDK 的同一 Host API

下面是类型契约摘要，方法均为异步；Go 采用 `context.Context`，QuickJS 采用 `AbortSignal` 风格 SDK token。并非已有实现。

| API | 输入/输出 | 所有权与边界 |
| --- | --- | --- |
| `commands.register(id, handler)` / `execute(id,args)` | JSON arguments → JSON result | 注册项绑定插件实例；命令元数据来自 manifest |
| `documents.read(uri, range?)` | `DocumentSnapshot {uri,version,text,range}` | 只按需读取；大文件分页；不自动复制所有 buffer |
| `documents.applyEdit(edits, expectedVersions)` | `{applied,rejections}` | Host 检查版本，产生一次可撤销编辑；变更从 Host 回送 CM |
| `documents.subscribe(selector, options)` | 版本化 change stream | 默认只变更摘要，订阅者明确选择文本 delta |
| `languages.registerServer(id, resolver)` | `ServerContext → ServerDescriptor` | Host 直接管理进程与 LSP；插件只解析工具链/配置 |
| `toolchains.register(id, provider)` | `ProbeRequest → ToolchainSnapshot[]` | 探测结果按路径/版本缓存，可手动刷新 |
| `tasks.registerProvider(id, provider)` | `TaskRequest → TaskPlan` | Host 运行和取消任务，插件无需转发每行输出 |
| `build.registerProvider(id, provider)` | `BuildRequest → TaskPlan`；`collectArtifacts → BuildArtifact[]` | action、target、buildConfiguration 同构；任务完成后登记产物 |
| `debug.registerAdapter(id, resolver)` | `LaunchContext → AdapterDescriptor` | stdio/socket transport 由 Host 直连 DAP，不让插件逐包代理 |
| `devices.registerProvider(id, provider)` | detect/prepare/release lease | 串口、探针锁归 Host，flash/debug/monitor 协调 |
| `problems.registerMatcher(id, definition)` | 匹配规则描述 → Registration | 默认由 manifest 提供；动态规则也交 Host 解释，不经插件逐行转发 |
| `views.registerDataSource(id, provider)` | `getChildren(parent,cursor) → Page<TreeItem>` | 稳定 id、分页、局部更新；SwiftUI 负责渲染 |
| `settings.read/observe(key,scope)` | JSON setting + provenance | 默认值/用户/工作区层次由 Host 解析 |
| `output.append(channel,chunk)` / `progress.report` | 有界输出/进度事件 | 最多 30Hz 批量通知 UI；stderr 和输出不进入编辑器 DOM |
| `process.run(spec)` / `terminal.create(spec)` | `ProcessHandle` / `TerminalHandle` | Host 管进程树、取消、cwd/env/退出码；无 shell 字符串拼接要求 |
| `workspace.findFiles(query, cursor)` | 分页 URI 结果 | 复用 Host 文件索引及 exclude，不让每插件建一份索引 |
| `workspace.fs.read/write/stat/watch` | 有界字节块、文件元数据、变更事件 | 工程配置等非编辑文档数据；打开中的文档必须走 DocumentService，写入也检查冲突 |

共同类型：

```text
Registration { id, dispose() }
DisposableStore { add(resource), disposeAll() }
ToolchainSnapshot { id, version, architecture, executablePaths, environment, fingerprint, environmentDigest?, configurationDigest? }
TaskPlan { runId, nodes: TaskNode[], roots: TaskId[] }
BuildRequest { runId, workspaceId, action, target?, buildConfiguration?, toolchainId?, options? }
BuildArtifact {
  artifactId, buildRunId, taskId, role, kind, uri,
  toolchainId, buildConfiguration, debuggable,
  targetTriple?, metadata?
}
AdapterDescriptor {
  transport: {kind:"stdio", executable, args, cwd?, env?}
           | {kind:"tcp", host, port, ownedProcessHandle?},
  configuration: JSON,
  sourceMap?: JSON
}
```

`TaskNode` 的依赖和资源声明位于节点上，不另行维护一份 edges/resources；以 [构建任务契约](04-build-debug-embedded.md#taskplan-与进程) 为权威。`BuildArtifact.kind` 以 [build-artifact.schema.json](../contracts/build-artifact.schema.json) 为准，当前为 `executable`、`firmware`、`symbols`、`compileCommands`、`library`、`map`、`other`；`taskId`、`role`、`buildConfiguration`、`debuggable` 均必需，target 使用可选 `targetTriple`。Build/Debug 文档定义就绪与取消语义；SDK 只依赖这些核心类型，不给 CMake、SwiftPM 或 ESP-IDF 各写一条特殊 Host 路径。新语言通过 provider 注册接入，Host 不新增语言 `switch`。

TCP adapter 的 factory 返回需启动的 owned process 与 endpoint/readiness 描述，由 Host 启动、等就绪、连接、结束回收；例如 `dlv dap` 走 TCP，不能误当 stdio adapter。`AdapterDescriptor` 只是启动描述，连接上的 DAP 用自己的 `seq/type/request_seq` envelope；不套入本节插件 JSON-RPC。配置、就绪和 transport 细节以 [调试契约](04-build-debug-embedded.md) 为准。

SDK 的 Go 和 JS 接口必须从同一份协议定义生成序列化类型与错误码。设计阶段先冻结 JSON wire 语义，后续实现时再选轻量代码生成工具；不能分别手写出语义不同的两个 API。

## 7. QuickJS 执行模型

- 插件入口导出 `activate(context)` 和可选 `deactivate()`；`context.subscriptions` 收集 disposer。`import "woody:host"` 是 helper 注入的模块。
- 模块解析只支持包内相对 ES module 和 `woody:*` 宿主模块；没有 npm 安装/运行时依赖解析。作者可以预先将依赖打包为标准 JS，但不能把依赖 Node API 的包直接当成兼容模块。
- QuickJS helper 嵌入引擎 C API；不提供 Node、DOM、`window`、`document`、`require` 或 `process`。文件、计时器、进程、网络等异步能力仅经 Host 模块暴露。QuickJS 自带 CLI 的 `std`/`os` 不作为 Woody SDK 导出。
- Host I/O 在原生异步层运行，完成结果送回所属 runtime 的串行队列；scheduler 调用 pending jobs 执行 promise continuation。引擎拥有 Promise 并不等于自带 Woody 的 I/O event loop。
- `console` 转到 Host output；`setTimeout` 由 helper 的 timer registry 承担，实例退出时取消。重 CPU 工作必须分片或用 Go，不把任务计划解析写成阻塞几秒的同步循环。
- 目标每次 runtime job 不超过 8 ms；软超限记录，持续执行超过 50 ms 可经中断钩子中止并返回插件错误。耗时 I/O 通过 promise 等待，不计为 JS 正在执行的预算。上述阈值在性能 spike 后可调整。
- 源 `.mjs` 是分发格式；不将 QuickJS bytecode 当稳定 SDK 或插件包 ABI。缓存只能由当前应用引擎生成，key 包含引擎版本、源码 hash、SDK 版本，更新后丢弃。

官方说明 QuickJS bytecode 绑定具体引擎版本，内存上限及中断由 C API 设置；本设计据此选择源码分发和有界执行。[QuickJS 脚本求值与内存管理](https://bellard.org/quickjs/quickjs.html#Script-evaluation)

## 8. 主题、快捷键与 UI 扩展

### 8.1 主题是一份数据

主题包不启动 QuickJS。同一个 semantic-token JSON 由 SwiftUI theme adapter 和 CodeMirror theme/highlight adapter 消费，不能分别维护两套近似颜色。默认 One Dark Pro 的来源、令牌和视觉验收见 [产品与交互](01-product-and-ux.md)。用户自定义主题可覆盖界面、编辑器、syntax 和 diagnostic 色组；字体、缩进、透明度属于设置，避免所有主题重复定义。

主题切换用 CM6 `Compartment.reconfigure`，保留 selection、undo、scroll；SwiftUI 只更新受影响区域，不重建 WKWebView。插件不能以任意 CSS 改动整个编辑器或原生窗口。

### 8.2 快捷键在 Host 统一仲裁

优先级：临时 modal/命令面板 → 用户绑定 → 工作区绑定 → 插件绑定 → 默认绑定。这里主动保留个人快捷键优先权，与普通 settings 的工作区覆盖用户配置层级不同。相同优先级按显式顺序和后定义优先，设置界面列出 winner、被覆盖项与条件，不能靠随机插件加载顺序决定。用户可用 `disabled:true` 按 key/command 去除低层绑定。

`when` 支持有限语法：标识符、boolean/string 字面量、`!`、`&&`、`||`、`==`、`!=`、括号。无任意 JS/eval/正则执行。状态 key 包括 `editorFocus`、`inputFocus`、`terminalFocus`、`suggestVisible`、`paletteVisible`、`editorLangId`、`workspaceOpen`、`debugState`、`deviceConnected`。表达式编译为小 AST，仅在引用的 context key 更新时重新求值。

`cmd+k cmd+c` 为 chord；等待第二键目标 1 秒并显示提示。菜单 key equivalent、原生 responder 和 WebView 只允许一个入口执行命令。输入法 composition、普通文本及系统编辑快捷键先交文本控件；CM 的编辑动作经 command bridge 适配器进入同一 registry，防止 Host 和 CM 各执行一次。快捷键导入/导出为 JSON，冲突预览后直接生效。

### 8.3 普通插件与编辑器引擎扩展分开

普通插件通过 Host API 提交 diagnostics、decorations、completion items、code actions 和原生 view model，不访问 CM `EditorView`、DOM、WebKit 的 JS 对象。行内提示和标记按 viewport、文档版本及更新范围裁剪。插件不为一个结果建立持续第二份全文缓存。

CM language parser、theme adapter、绘制/测量扩展属于 `EditorEngine` 模块；首版仅由工程维护者随应用打包，按需 import。Manifest 的 `languages[].grammarModule` 只能引用应用内置 registry 中的模块 ID，不是任意文件路径或第三方 JS 入口。新语言插件即使暂时没有内置 grammar，仍可使用 plain text + LSP semantic highlighting、build、debug；安装插件不等于任意 Lezer/TextMate grammar 已可加载。普通插件的执行语言仍只有 Go/QuickJS。

将来若开放 renderer module，必须独立声明 API/内存/渲染预算，并通过真实大文件/分栏场景验证；它不是首版通用插件的必备能力。这样既保留主题、快捷键、语言/构建功能的扩展性，也保护编辑时的热路径。

### 8.4 设备贡献与日志规则

`deviceProviders` 在 manifest 中声明 id、label、transportKinds/actions 等元数据；activate 后通过 `devices.registerProvider` 注册实际 detect/prepare handler。宿主据此关联设备视图与任务资源，接口发现不需要给设备插件开放 SwiftUI/DOM。

`problemMatchers` 为纯数据，每项给出 id、label 与 definition。definition 二选一：包内相对 `path` 指向相同规则结构的 JSON，或 `inline` 有界规则。首版 inline grammar 使用宿主 ICU regular expression、有限 `maxWindowLines`（1–8）及 `maxLineBytes`（不超过 1 MiB），声明 file/line/message 等 capture、行列起点与 columnEncoding。Host 在后台按有限窗口解析，不能为匹配器保留整份日志；输入超限时保留原始输出并记录未解析原因。

规则文件由加载器独立校验；manifest 通过不证明其内容有效。动态 matcher 也只能提交同样的规则数据，不能在每行输出时调用 Go/JS handler。路径规范化、转 UTF-16、来源去重和 document/build version 归 ProblemsService，细节见 [构建输出设计](04-build-debug-embedded.md#4-任务状态输出与取消)。

### 8.5 顶部工具栏和底部状态栏

在 `woody-plugin.json` 的 `contributes.menus` 里声明条目。`toolbar` 对应窗口内的工具栏，`statusBar` 对应窗口内的状态栏。macOS 系统菜单由宿主创建，插件通过 `contributes.commands` 注册的命令可在命令面板（`⌘⇧P`）中搜索。不带 `command` 的条目只显示信息，带 `command` 的条目可以点击或用键盘执行。静态条目在发现插件时就能显示。

```json
{
  "contributes": {
    "commands": [{"id": "example.native.checkCompiler", "title": "Check Compiler"}],
    "menus": [
      {"location": "toolbar", "id": "check-compiler", "command": "example.native.checkCompiler", "icon": "tools", "when": "editorLangId == 'c'"},
      {"location": "statusBar", "id": "compiler-version", "title": "Compiler", "alignment": "left", "order": 10, "visible": false}
    ]
  }
}
```

| 字段 | 用途 |
| --- | --- |
| `id`、`title` | 在同一插件的同一栏内用稳定的 ID 标识条目。带命令的条目默认采用命令 ID 和命令标题，纯文本条目需要显式提供两者。 |
| `alignment`、`order` | 可选 `left` 或 `right`，顶栏默认靠右，底栏默认靠左。同一侧按 `order` 升序排列，默认值为 0，并列时按插件和条目 ID 排序。空间不足时从该侧的更多菜单访问。 |
| `icon`、`tooltip` | 可选。图标使用 Woody 内置 Solar 名称，例如 `folder`、`tools`、`terminal`。悬停文字适合放完整路径和版本。 |
| `when`、`visible`、`enabled` | `when` 支持快捷键使用的上下文表达式，例如 `workspaceOpen` 和 `editorLangId == 'c'`。`visible` 和 `enabled` 默认均为 true。 |

QuickJS 的命令回调可以更新已声明的条目。
```js
import {workbench} from "woody:host";

await workbench.updateItem("statusBar", "compiler-version", {title: version, visible: true});
```

Go SDK 对应的方法是 `host.UpdateBarItem(ctx, location, id, changes)`。两种 SDK 都可更新 `title`、`tooltip`、`icon`、`visible` 和 `enabled`。更新只作用于当前工作区中该插件自己的条目。插件宿主因空闲退出时保留最后的显示值，停用插件会卸下两栏中的条目，重新启用时采用 manifest 默认值。

两个可安装的示例演示了完整流程。[QuickJS 编译器版本](../SDK/Examples/native-provider) · [Go 工作区文件计数](../SDK/Examples/workspace-count)

## 9. 内置贡献分组

| 内置包 | 形式 | 贡献 |
| --- | --- | --- |
| `woody.theme` | declarative | `woody.theme.one-dark-pro` 默认主题 |
| `woody.language-*` | declarative + 按需 QuickJS resolver | 六类语言的文件映射、语法入口、LSP/toolchain 绑定 |
| `woody.build-*` | declarative + 按需 QuickJS | CMake、SwiftPM、Go、Python、TypeScript、ESP-IDF 的 task/build plan |
| `woody.debug-lldb` | declarative + 按需 resolver | `woody.lldb`，Host 直连 LLVM DAP adapter |
| `woody.debug-python/go` | declarative + 按需 resolver | `woody.debugpy`、`woody.delve` |
| `woody.esp-idf` | declarative + 按需 QuickJS | 设备、工具链、build/flash/monitor、`woody.esp-gdb` adapter 定位 |

ESP 的 Go DAP↔GDB/MI adapter 是 Host 管理的调试工具，可独立进程启停；其 manifest 注册本身不能让 Go 插件宿主再驻留一份。编译器和 SDK 的体积/常驻内存单独计入工具链，不藏入“编辑器很小”的宣传数字。

## 10. 实现前的验证与退出标准

实现以三条集成链为验收主体，不反复堆单测：

1. 同一份示例能力分别用 QuickJS 和 Go 注册命令及 build provider，能获取版本化文档片段、提交一次可撤销编辑、执行可取消任务；相同输入返回等价 wire result。
2. 插件挂起/崩溃/更新后 UI 继续输入，旧 handler 和旧 generation 的结果失效；并发两个窗口、两个 workspace 无重复执行或资源泄漏。
3. 只启用主题和快捷键不启动执行进程；按需启动/退出 QuickJS，十个轻插件和一个 Go 插件的完整 footprint、执行时间和日志洪峰有可复查采样。

协议边界的必要检查覆盖 UTF-8 framing、UTF-16 Unicode 位置、request/response 配对、取消竞态、版本拒绝、重复 dispose、in-flight 背压。构建/flash/debug 的端到端验收归相应 feature 阶段，不以 manifest 校验通过宣称它们已可用。

已定方案：Go IPC + QuickJS；声明式 UI；Host 集中资源与任务；无 Node 内置链；不兼容整个 VS Code 扩展市场。待 spike 决定的是资源阈值和 SDK 代码生成工具，不影响以上架构边界。

## 11. 依赖与来源记录

核对日期：2026-11-25。以下为事实来源，本文其余 API、数字和生命周期是 Woody 的设计选择。

| 来源 | 核实事实 | 对本方案的影响 |
| --- | --- | --- |
| [QuickJS 官方手册](https://bellard.org/quickjs/quickjs.html) | 可嵌入 C API、runtime/context、内存上限、中断、bytecode 版本耦合；MIT 许可 | 源 JS 分发、host event loop；随 bundle 保留许可证 |
| [Go plugin 官方文档](https://pkg.go.dev/plugin) | 无卸载能力，工具链与依赖版本要求 | Go 以可执行程序 + RPC 分发 |
| [JSON-RPC 2.0](https://www.jsonrpc.org/specification) | request/response/notification 与标准错误语义 | 复用 envelope，自定义 framing/生命周期 |

语言服务、DAP adapter、ESP 工具链落地固定版本时分别保留其分发声明；QuickJS 的 MIT 许可不替代这些组件各自的许可。Woody 自己的开源许可证由项目所有者决定，设计阶段不擅自确定。
