# 语言服务与内置语言方案

状态：设计基线，尚未实现客户端或服务器集成。查证日期：2026-11-25。内置语言是产品能力，不意味着启动时把所有服务器和 SDK 加载进内存。

## 1. 内置能力的定义

App 自带六类语言的识别、语法模块、LSP adapter、工具链探测/配置 UI、默认设置和能力映射。首版发行包另带可独立运行的原生 TypeScript LSP 与标准库；其他大型 SDK 使用本机工具链，缺少时展示设置/安装入口。clangd、gopls 和 Python 服务可由工具管理页按需配置或安装到 app support；不默认下载 Xcode、Go、Python 或整套 ESP-IDF。

首次打开文件：基础编辑和高亮立即可用 → 发现匹配工具 → 异步 initialize → 启用服务实际声明的能力。没有服务器时仍能编辑，但状态为“语言工具缺失”，不能把语法高亮算作 LSP 已就绪。内置验收要求每个语言在具备规定工具链的干净环境通过下表核心能力，不能只证明 generic LSP 可发消息。

| 语言 | CM6 syntax（懒加载） | 默认 LSP / 启动方式 | 工程上下文 / 核心验收 |
|---|---|---|---|
| C | `@codemirror/lang-cpp` 的 C 支持 | clangd，stdio | compilation database；补全、诊断、定义、引用、rename、格式化 |
| C++ | 同上 | 与 C 共用 clangd session | CMake target / flags / headers；跨文件定义与模板诊断 |
| Swift | `@codemirror/legacy-modes/mode/swift` + StreamLanguage | 所选 toolchain 的 `sourcekit-lsp`，stdio | SwiftPM / BSP；补全、诊断、定义、跨文件引用/rename；完整项目先 build |
| Python | `@codemirror/lang-python` | `pylsp`（Python LSP Server + Jedi、Rope、Pyflakes） | 选定解释器/venv；补全、诊断、定义、引用、rename；format由单一provider负责 |
| Go | `@codemirror/lang-go` | `gopls`，stdio | go.mod / go.work；补全、诊断、定义、引用、rename、format/imports |
| TypeScript / TSX | `@codemirror/lang-javascript`，typescript / jsx 选项 | 随 App 的原生 Go TypeScript compiler LSP，`tsc --lsp --stdio` | tsconfig/jsconfig；补全、诊断、定义、引用、rename、语义token；不启动Node |

grammar 映射以 CM 官方 [language-data](https://github.com/codemirror/language-data/blob/main/src/language-data.ts) 为依据。Swift 的 StreamLanguage 是基础词法高亮，不宣称已有官方完整 Swift Lezer parse tree；结构化语义功能交 SourceKit-LSP。C 与 C++ 共用服务器，但使用正确的 languageId / 编译参数。JS / JSX 作为 TS 家族同 adapter 的附带支持，不额外拉起另一进程。

## 2. 服务器取得与版本

工具路径优先：工作区显式配置 → 用户配置 → 当前选定工具链 → 受管已安装版本 → PATH。每次解析产生不可变 `ToolchainSnapshot`（路径、架构、版本、环境 fingerprint）；LSP、build、debug 引用同一 snapshot。切换工具链会使旧 session 与旧产物失效，不能表面切换 Swift compiler 但继续使用旧 sourcekitd。

- **C/C++**：先探测所选 LLVM / Xcode 可用的 clangd，运行版本和 initialize 兼容探测；Apple CLT 不保证任何版本都附带满足要求的 clangd，缺少时提供匹配 LLVM 包配置入口。不要仅凭 `xcrun` 存在标就绪。
- **Swift**：由 `xcrun --find sourcekit-lsp` 或选定 `.xctoolchain` 解析，必须匹配同一 toolchain 的 swift / SDK / sourcekitd。SwiftPM 为首版完整场景；`.xcodeproj` / `.xcworkspace` 提供额外 BSP 集成后才能承诺完整语义，只有识别后缀不代表完整 Xcode 项目支持。[SourceKit-LSP 官方仓库](https://github.com/swiftlang/sourcekit-lsp)
- **Python**：受管服务 venv 与被分析工程 venv 分开；`pylsp` 配置 Jedi 环境指向工程解释器，安装依赖不污染工程。首版提供 Rope 重命名与单一诊断来源，避免同时开启多套 linter。解释器切换后重建 session。服务与 Jedi/Rope/Pyflakes 的发布组合由出货时工具链 lock 固定。[Python LSP Server](https://github.com/python-lsp/python-lsp-server)
- **Go**：匹配 Go 版本的 gopls 可来自 PATH 或受管安装；为 module/workspace 缓存配置。安装不使用 App 内 Go 编译器常驻服务。[gopls 官方文档](https://go.dev/gopls/)
- **TypeScript**：使用原生可执行文件与同版本内嵌/配套 `lib*.d.ts`。不用 npm wrapper 作为启动器，也不随 App 带 `typescript-language-server` / tsserver 的 Node 链。

版本 lock 必须记 `toolId/version/platform/sourceRef/executableRelativePath/requiredAssets/probe`，用户可覆盖路径并显示覆盖来源。本轮不虚构所有工具已通过验证的精确版本。实现里程碑 P2 的交付件是实际可下载或可构建的固定版本清单与验收记录；没有它不发称“全语言就绪”的版本。

## 3. TypeScript 的无 Node 路径

查阅官方迁移仓库可知原生工程已迁至 TypeScript 主仓。不能继续拿旧预览 README 的 WIP 表或 `tsgo` 名称当作发行接口。当前主仓的原生入口与 LSP 子命令是对接依据，发布时以所 pin 的源代码和二进制 smoke 为准。[原生入口](https://github.com/microsoft/TypeScript/tree/main/tsc/cmd/tsc)

选择 **Woody 打包的原生 TypeScript Go server**：从 pin 的官方源构建/取得 Mach-O 与标准库，只运行 native executable。上游 npm 包中的 wrapper / JS API 不进入编辑器。服务仍可能为 JS 自动类型获取调用 npm；因此 Woody 发行 variant 明确禁用 automatic type acquisition，并在构建时移除/替换 npm install callback，返回结构化“自动类型获取关闭”。项目显式已有 `node_modules/@types` 是可读的类型文件，不要求运行 Node。该小补丁需保存源 ref / patch / NOTICE，并跟随 upstream 更新，不另做语言服务分叉。

这是必须实现和验收的打包策略，当前仓库没有该 binary 或补丁。验收在 PATH 无 node/npm/npx 的环境，覆盖 TS、TSX、monorepo project references、缺失类型与 JavaScript implicit project；观察子进程树确认没有隐性 npm 启动。不使用“可执行文件是 Go”单独证明无 Node 依赖。官方原生 LSP 入口的 npm hook 可见 [LSP 实现](https://github.com/microsoft/TypeScript/blob/main/tsc/cmd/tsc/lsp.go)。

若指定版本缺少某项能力则状态页显示真实缺口，补齐受管原生版本后才通过该项验收；不自动换回 Node tsserver。Deno LSP 适用于用户选择的 Deno 工程，可作为可选 adapter，不用它替代通用 TypeScript/tsconfig 语义。

## 4. LSP Client 的最小完整面

采用 LSP 3.17 的稳定公共能力，按 server capabilities 协商，不声称实现所有协议扩展。Swift 原生客户端拥有连接与 JSON parser，不在 WKWebView 内加载第二套语言客户端。

| 能力组 | 首版范围 |
|---|---|
| 连接 | Content-Length framing / JSON-RPC、initialize / initialized、shutdown / exit、超时 / cancel、stderr、动态注册与进度 |
| 同步 | didOpen/change/save/close、incremental 与 full sync、workspaceFolders / configuration / watched files |
| 编辑 | completion + resolve、signatureHelp、hover、definition/typeDefinition/implementation、references、document/workspace symbols |
| 改写 | prepareRename/rename、format/rangeFormat、codeAction/resolve、WorkspaceEdit（含文件 create/rename/delete）、executeCommand |
| 表现 | publish/pull diagnostics 按能力选择、semanticTokens full/delta/range、documentHighlight、folding ranges；inlay hints默认按需 |

只向 server 宣告已实现的 client capability。某版本 server 不支持 semantic tokens / pull diagnostics / prepareRename 时，用其支持路径回退；不要宣告支持后丢弃服务请求。Markdown hover 渲染为有限展示组件，普通文字与代码块即可，不构建另一套网页平台。

不同连接拥有独立 request id namespace、pending 请求和 generation；JSON-RPC transport 与插件复用底层 framing 工具但业务协议类型独立。DAP 则有独立 seq/request/response codec，不能复用 JSON-RPC 消息模型。[LSP 3.17 规范](https://microsoft.github.io/language-server-protocol/specifications/lsp/3.17/specification/)

## 5. 位置、同步和过期结果

Host 初始化只宣告 `positionEncodings:["utf-16"]`，服务端按规范回退/选择 UTF-16；不支持此编码的异常 server 标为不兼容。桥中 CM offset 是 UTF-16，LSP 是零基 line / character；CM line() API 的行号要转换为一基。Swift/Go 必须使用 code unit 长度，不用 grapheme count / rune count。所有文档 URI 做 file scheme 与百分号编码，不能把含空格路径直接拼接成 URI。

CM transaction → native mirror ACK → 合并 didChange（16–32ms）；补全、hover、保存、重命名等请求前先 flush 该文档待发 change。LSP 若只支持 full sync，宿主在 debounce 后发送一次全文，明确增加序列化成本；大文件策略可停止该 server 的文档同步并显示受限。不能对 full-sync server 发送自创增量消息。

每个 pending UI request 捕获 `(serverGeneration, documentId, documentVersion, selection/requestKey)`；返回时不匹配即取消/丢弃，不把旧补全贴到新光标。server 没有在 response 自带文档版本，不等于结果能无条件复用。`publishDiagnostics` 带 version 则严格验证；未带 version 的只作 provisional diagnostics，新的 edit 后先置灰/清除，不能假装知道它对应的版本。Quick Fix 重新按当前文本申请 codeAction 后再做版本检查。

WorkspaceEdit 在 native 编排，先展示多文件预览，检查 `TextDocumentEdit.version`、所有受影响文件与 composition；全部检查完成才短暂获取编辑 lease 并提交一个 undo group。文件操作失败时回滚已提交部分并展示失败，不能只完成第一份文件仍报 rename 成功。

## 6. 工程、索引与性能策略

session 复用键为 `workspace root + serverId + toolchain fingerprint + effective settings`。C 与 C++ 同 server，同 SwiftPM 工程复用一个 SourceKit，Go go.work 内可复用一个 gopls；多根工作区只在该 server 真实支持 workspaceFolders 时合并，不强行混合不同 SDK、Python venv 或 ESP target。

只在打开语言文件或用户主动要求 workspace symbols 时启动；一次最多一个重型初始索引启动，另一栏所需 server 可优先插队。不是把所有协议请求限制为串行；补全/输入优先，workspace analysis 后置。语言 server 没有通用暂停索引命令，只使用已确认的 server 配置或延后启动，不能假定发送 `pauseIndexing` 即生效。

- C/C++ 使用实际 target 的 `compile_commands.json`；切换 Debug/Release、ESP target、SDK 或宏会切换 database 并失效诊断。不要手填一组 include path 冒充 CMake context。[clangd compile commands](https://clangd.llvm.org/design/compile-commands)
- clangd 的 background index 与并发可按项目设置，索引保留在磁盘；ESP 优先选支持目标的 Espressif clangd/toolchain，不能保证普通 Apple clangd理解全部 Xtensa flags。
- SourceKit 的跨模块索引依赖构建上下文；build 完成后通知/刷新，不自行复制 sourcekit 索引为另一个内存数据库。SwiftPM 使用 SourceKit 自身的项目识别与上下文；未来 Xcode/BSP 插件另行提供 BSP 语义构建上下文，普通 TaskPlan 不等于 BSP。
- gopls 使用 `directoryFilters` 排除依赖与生成目录；不使用已标 obsolete / no effect 的 `memoryMode` 作为节省内存证据。[gopls settings](https://go.dev/gopls/settings)
- Python 不默认导入所有 site-packages 或开启全部 pylsp 插件；Rope 初始化和额外 lint 计入 profile。
- 没有打开文档、活跃请求或用户 pin 的 server，120s 后 shutdown，随后 exit，超时才终止进程。dirty 文本保留在 DocumentService，下次启动从镜像重新 didOpen；停止 server 不丢编辑内容。
- diagnosis ring 按源/URI/version替换，旧结果不累计；默认单文档最大保留1000条、workspace10000条并显示截断计数。CM decorations 只覆盖 visibleRanges 附近，Problems完整可分页读取结果。

## 7. 接入一种新语言

1. Manifest 声明 languageId / 文件规则、server provider、toolchain 及命令。无需修改 Shell 的语言 switch。
2. Go/QuickJS resolver 根据 workspace context 返回 executable/args/env/roots/initializationOptions。
3. Host 直接起 server 并做 capability negotiation；UI 从能力启用菜单。
4. 若需 build/debug，注册独立 BuildProvider 和 DebugAdapterProvider；与 LSP provider 可以来自不同插件，不互相 import。
5. grammarModule 只能引用 App 已打包的 CM engine 模块。暂缺 grammar 的新语言可先普通文本 + LSP semantic；不将第三方 JS 任意注入 WK 页面。

## 8. 真实验收矩阵（P2/P3 待执行）

| ID | Fixture / 操作 | 证据 |
|---|---|---|
| LS-C | 小型 CMake C 与 C++ 跨文件工程；修改 header、切 target | 实际诊断/补全/跳转/rename、database路径、server版本 |
| LS-SW | 两模块 SwiftPM + SDK import；首次未build与build后 | 能力状态、正确补全、跨模块引用、匹配toolchain路径 |
| LS-PY | 两个依赖不同的venv + 非ASCII源码 | 解释器切换结果、Jedi补全、Pyflakes诊断、Rope跨文件rename |
| LS-GO | go.work 两模块；生成目录exclude | imports/rename、诊断、只起一个兼容session、profile |
| LS-TS | TS/TSX、project references、missing @types，无Node PATH | 六项语言能力、无npm进程、类型错误与CLI一致 |
| LS-UTF | emoji、中文、组合字、CRLF文件和含空格路径 | 诊断与rename准确落点、保存字节符合原EOL |
| LS-LIFE | 输入中server崩溃、切配置、旧response迟到 | 文档持续可用、旧结果丢弃、重启后didOpen文本正确 |

安装成功或新增测试都不等于完成这些验收；只在真实fixture通过后填入版本和结果。
