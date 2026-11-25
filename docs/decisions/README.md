# 设计决策记录

状态：设计阶段选型基线；当前实现与实测取舍见 [实施记录](../07-delivery-plan.md)。详细约束在对应方案，不以此表重复定义类型。

| 决策 | 选择与原因 | 评估过的替代 | 何时重新评估 |
|---|---|---|---|
| ADR-01 原生壳层 | SwiftUI + AppKit，只有代码surface用CM6 | 全网页壳层会复制桌面交互与额外render层；纯TextView不满足指定CM6 | P0 WebKit输入或footprint无法达到目标 |
| ADR-02 视图数量 | 每窗口1个WK、最多2个可见EditorView，tab只持状态 | 每tab一个WK带来不可接受的基础成本；每pane一个WK增加内存与同步 | 实测双栏焦点/布局问题且单WK无法解决 |
| ADR-03 文档所有权 | CM单一transaction序列，native增量镜像持久化；cold交接 | native逐键回传再绘制会增加输入时延；只在JS存文档不利于保存/LSP恢复 | bridge profile或正确性证据要求修改 |
| ADR-04 插件运行时 | app级懒起QuickJS helper + Go sidecar；声明包零runtime | Node host违反用户约束；Go动态plugin不可卸载且ABI耦合；每轻插件一进程过重 | runtime job或heap数据表明共享helper不合适 |
| ADR-05 扩展边界 | commands/tasks/build/artifacts/debug/toolchains/devices分离 | 各语言自行spawn/debug会重复生命周期、锁、输出与UI | 新语言无法通过现有契约表达真实需要 |
| ADR-06 调试 | 宿主DAP；主机LLDB，ESP用Go DAP↔MI + Espressif GDB/OpenOCD | 嵌入LLDB库耦合App；复用Node adapter违约；强推LLDB到Xtensa无依据 | vendor GDB原生DAP完成两架构硬件验收 |
| ADR-07 TS无Node | 打包native Go TS与标准库，禁自动npm acquisition | tsserver/vtsls需要Node；Deno语义不能泛化普通TS项目 | upstream原生能力或打包接口变化 |
| ADR-08 终端与主题 | 任务专用native PTY renderer；One Dark Pro单token源 | 新增xterm WebView扩大render成本；两套颜色配置易漂移 | SwiftTerm实测/OS兼容不合格或token缺失 |
| ADR-09 验证节奏 | 完成纵向场景后集中协议/功能/profile检查 | 空桩单测与反复全量重跑不能证明输入和板卡效果 | 新故障/协议变更需要补有针对性的验证 |

不为首版增加复杂插件市场、容器沙箱、远程开发、多租户或同步系统。后续扩展可以另立决策，不能因为设计可扩展就把未实现能力写成已支持。
