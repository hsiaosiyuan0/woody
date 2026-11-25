# 内存、渲染与验证计划

状态：设计阶段制定的候选预算和完整验收协议。已有可运行 App 及部分 Release 实测，当前证据和缺口见 [实施记录](07-delivery-plan.md)；下表不代表全部通过。 阈值是选定架构的目标与初始降级策略；必须经 P0 原型测量后再确认产品承诺。

## 1. 优先解决的成本

1. 一个工作区窗口一个 WKWebView，标签页复用状态，最多两个可见 CM EditorView；不要靠多 WebView 切换掩盖问题。
2. 输入在 CM 内立即提交。bridge 只发增量，SwiftUI 只收摘要；逐键不得 stringify 全文、等待 RPC 或发布整个 Workspace。
3. CM viewport + visibleRanges 限制 DOM 和装饰范围；语法、语言服务和插件按需加载。DOM 虚拟化不能消除文本、parse tree、undo 的内存。
4. LSP、编译器、debug adapter 是独立成本，既单列也纳入总量；用停闲置工具而非藏统计范围降低占用。
5. 界面不放模糊、毛玻璃、minimap、逐行富文本日志和可见区外的复杂 inline widgets。字体/行高稳定，先做像素清晰与输入正确性。

## 2. 统计口径

`coreFootprint = Woody + 归属本次实例的 WebContent + WebKit GPU/Networking + 自有 helper/Go插件`。`inclusiveFootprint = coreFootprint + LSP及其XPC + build/debug/device工具`。用物理 footprint / compressed footprint 与峰值曲线；RSS 是辅助指标，不与 footprint 混成一个数。MiB = 1024² bytes。

WK 辅助进程可能由系统服务拉起，不一定是 Woody 的直接 PPID 子进程；测量必须用 Instruments 的进程生命周期/归属与已记录 PID 关联，不能 `ps --ppid` 后漏掉整个 WebContent。多个窗口复用系统服务时同一个 PID 只计一次，附每窗口增量；如果共享 GPU 无法精确归因，记录独占测试与共享环境范围，不伪造精确值。

常规资源面板可以准确列自有可跟踪工具进程和 runtime heap；无法经公开 API 获得的 WebKit 明细显示未知，并引导开发诊断工具。发行 App 不用 private `_webProcessIdentifier` API 来满足性能面板。发布验收在单一 Woody 实例的干净测量环境完成，关闭 Safari Inspector 和调试器；全程记录系统、机型与其他 WebKit 应用。

固定首个基准环境为 Apple Silicon、16GiB RAM、macOS14+、2×显示缩放、60Hz，Release build，默认 SF Mono 14/22、One Dark Pro；具体机型、OS build、Swift/CM/QuickJS版本和git commit每次写入结果。120Hz另测8.3ms帧预算，但不把60Hz结果推广为120Hz通过。

## 3. 产品目标与测量方法

| ID | 场景 | 候选通过目标 | 测量 |
|---|---|---|---|
| PF-01 | 空工作区，1个编辑surface，稳定30s，无LSP/helper | core ≤180MiB；闲置CPU≤1%单核均值 | footprint、30s采样；明确包含WebContent |
| PF-02 | 10个100KiB热标签，单栏持续输入 | core ≤250MiB；标签不增加WebView数 | 连续5min曲线、DOM/editor计数 |
| PF-03 | 同文件两栏编辑、每秒切换、共享undo | 相对PF-02增量≤50MiB，且无重复history | heap / allocation / DOM counters，5min |
| PF-04 | 普通文件连续输入/选择/滚动 | 60Hz下脚本输入→下一rAF代理p95≤16.7ms；无>50ms同步编辑任务 | JS标记与WK timeline，1000次输入；见下述代理局限 |
| PF-05 | 首次启动至可编辑100KiB文件，不等LSP | cold p95≤1.5s；warm p95≤700ms | 10次独立进程启动、signpost；排除Xcode attach |
| PF-06 | 10MiB / 100k行与200k字符长行 | 轻量模式输入代理p95≤32ms；无无限布局或崩溃 | normal/long-line两fixture分开；内存峰值并列 |
| PF-07 | 200个标签来回激活100轮 | 清理后平台期≤起始+20MiB或5%（较大者） | 稳定期斜率、survivingWK/handler/EditorView/closure |
| PF-08 | 1个轻QuickJS插件 / 20个声明主题 | 声明主题零执行进程；helper基础≤48MiB、实例预算按03 | 启动/退出事件与JS heap；不只看引擎sizeof |
| PF-09 | 10k行/s构建或串口输出、面板开/关 | ring上限生效，UI≤30Hz刷新；输入仍满足PF-04 | 带序号输出、丢弃计数、profile；日志完整性另测 |
| PF-10 | 单语言服务 / 六语言混合workspace | 仅需要的服务启动；闲置120s退出；inclusive成本如实列出 | 每个server footprint/峰值/CPU和工具chain版本 |

`requestAnimationFrame` 回调只表示调度到下一帧附近，**不证明像素已显示**。PF-04/PF-06 记录 beforeinput→CM transaction→requestMeasure→rAF 的软件代理时延，配合 WebKit rendering timeline / dropped frame 统计；产品发布若宣称“按键到显示”时延，必须补高帧率录屏或等价端到端测量，不能把桥接ACK或rAF时间冒充显示延迟。

这些目标不能用加总静态预算表替代实测；若 WebKit 基础 footprint 已超目标，记录真实基线、定位并调整产品约束，经新 ADR 解释后更新目标，不写一个已知不可达的绿色结果。

## 4. 有界数据策略

| 数据 | 初始预算 / 策略 | 触顶行为 |
|---|---|---|
| 热隐藏文档 | ≤20个 / 总文本32MiB | clean LRU降冷；dirty需durable checkpoint；可见大文档不强行驱逐 |
| 冷undo | 每doc4MiB / 总16MiB，活跃history也有上限 | 先压缩；截断旧组时可见提示；不删未保存文本 |
| bridge | 16–32ms或64KiB批次；正常待ACK256KiB以内 | 优先文本，丢可重建摘要/装饰，1MiB提示，8MiB极端暂停并可导出，见02 |
| hover/completion | 一个活动request context、最近结果LRU | 光标/version变化失效；不缓存每个光标位置 |
| diagnostics | 每doc1000 / workspace10000 | 明示截断，Problems分页读取，按provider/URI/version替换 |
| 输出 | 内存2MiB/会话，总8MiB；磁盘20MiB/会话轮转 | 旧UI行驱逐，保留截断提示；matcher在截断前消费 |
| 变量与栈帧 | 按展开和分页，默认首批100项 | “加载更多”；继续运行即失效整个stop generation |
| QuickJS | heap16MiB soft/32MiB hard /实例 | 报ResourceLimit、释放实例；不是操作系统RSS硬限制 |
| 索引 | 复用server磁盘索引，不建立宿主副本 | 排除依赖/生成目录、闲置server退出；不无条件杀活跃索引 |

`.toString()` 仅用于确有需要的传输快照与小范围读取，不在 updateListener 每键调用。日志不得记录源文件全文、每次token列表或完整变量树；此处是资源约束，不扩展成审计平台。

## 5. 大文件与极长行

加载前用文件大小、前部采样和流式行长扫描选择模式；不能先在Swift/JSON/JS各读一份全文后才判断文件过大。

| 模式 | 初始触发条件 | 具体行为 |
|---|---|---|
| 普通 | ≤2MiB，≤100k行，最长行≤20k UTF-16 | 基础语法、按需语义与完整编辑 |
| 轻量 | 2–20MiB，或行数/长行越界 | 禁用full semantic tokens/inlay/昂贵装饰，默认关wrap；syntax超预算可退plain；LSP需服务配置支持，full-sync大文本默认停用 |
| 范围查看 | >20MiB，或估算/已测超预算 | 只读窗口最大4MiB，行/字节范围导航；虚拟URI，不把片段作为真实URI全文发LSP |
| 显式完整打开 | >20且≤64MiB，用户主动选择 | 先显示预估资源与受限能力，完整加载后才允许编辑/保存；仍用轻量配置 |
| 超大 | >64MiB | 首版仅范围查看/外部打开，不承诺完整编辑；范围视图没有“保存完整文件”动作 |

这些是候选阈值，随测量可调整，但“部分文件不可伪装完整buffer”是固定语义。CM 的 viewport 不是磁盘分页；范围查看器有独立只读数据源、虚拟偏移映射和明显模式条。极长单行按range读取保持UTF-8边界，搜索走后台原文件流式扫描。不能为一个1MiB长行创建数十万span；超过解析预算关syntax，字符位置仍准确。

## 6. 视觉验收

主工作区图见 [可编辑SVG](design/woody-workspace.svg) 与 [PNG](design/woody-workspace.png)。图证明设计布局可审阅，不证明 WKWebView 的实际字体、Retina 或 SwiftUI pixel alignment 已通过。

P0/P1 在 1× / 2×、60 / 120Hz、最小窗口 / 双栏 / 全屏实机查看：英文代码、中文注释、emoji、组合字、tab、RTL混排、超长行、selected文本、IME候选；拖动分栏时无模糊拉伸。字体无远程请求，SF Mono不可用时Menlo回退，line-height不因semantic token变化跳动。

主题切换不得闪白、reload或丢selection/undo；One Dark Pro syntax按源色映射，native shell 使用同token family。对比增强是用户覆盖，不把主题原始低对比comment宣传成全量无障碍达标。断点pending/verified与当前执行行有形状差异，诊断状态不只靠颜色。

## 7. 一次闭环的验证节奏

设计阶段只跑交付检查：JSON / schema / 示例关联 / 文档链接 / SVG可解析与视觉检查；不生成App测试桩或反复跑空单测。

实现阶段：每个里程碑先完成可操作纵向流程，最后集中跑所涉协议正确性、一次功能场景和对应profile。只有新改动、失败或未解问题才重复相关检查。优先真场景：IME、两栏undo、保存竞态、LSP版本、build→breakpoint→step、ESP32 flash→monitor→JTAG；不用大量mock绿灯替代工具/板卡。

结果写 [结果模板](../planning/performance-result.template.json)，附commit、fixture生成方式、原始trace路径、每PID统计、sample数和fail项。初始 `status:not-run`、结果为null；未跑不能填0ms或passed。只提交小的摘要与可复现步骤，大trace放本地ignored路径。

## 8. 依据

CM 官方说明只渲染viewport及边缘，装饰应控制在需要的范围；虚拟化不会自动限制文档/语法/history成本。[CodeMirror guide](https://codemirror.net/docs/guide/)、[Reference](https://codemirror.net/docs/ref/)

WebKit app 的真实开销由独立content进程和平台层构成，需要跨进程观察；本方案的容量值是Woody目标，并非Apple给出的保证。[Apple WKWebView](https://developer.apple.com/documentation/webkit/wkwebview)
