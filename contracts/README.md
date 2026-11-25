# 可审阅的数据契约

本目录定义未来实现的数据形状，**没有插件加载器、SDK runtime、语言服务器、任务 runner 或调试器实现**。`.invalid` 是 schema 的标识域名，不是可访问服务；校验使用本地 schema，不向该域名请求。静态 schema 通过只证明数据结构符合本轮契约。

| 契约 | 示例 / 用途 |
|---|---|
| [workspace.schema.json](workspace.schema.json) | [workspace.json](examples/settings/workspace.json)：多根目录、设置与语言provider选择 |
| [keybindings.schema.json](keybindings.schema.json) | [keybindings.json](examples/settings/keybindings.json)：改绑、chord、when、取消默认绑定 |
| [theme.schema.json](theme.schema.json) | [one-dark-pro.json](examples/settings/one-dark-pro.json)：ui/editor/syntax/semantic四组 |
| [plugin-manifest.schema.json](plugin-manifest.schema.json) | [三类插件包](examples/plugins/README.md)：Go / QuickJS / declarative |
| [tasks.schema.json](tasks.schema.json) | [tasks.json](examples/workspace/tasks.json)：通用进程与provider任务 |
| [launch.schema.json](launch.schema.json) | [launch.json](examples/workspace/launch.json)：LLDB、Python、Go、ESP32 |
| [build-artifact.schema.json](build-artifact.schema.json) | [build-artifact.json](examples/workspace/build-artifact.json)：带buildRunId的构建结果 |
| [editor-bridge.md](editor-bridge.md) | CM↔Swift增量、版本、ACK和恢复，不是stdio协议 |

所有可分享配置使用 `version:"1"`；plugin 的 `apiVersion:"1.0"` 是独立RPC协议；EditorBridge的整数 `protocolVersion:1` 同样独立。当前阶段先冻结数据语义；实现有破坏性改动必须同时修改 schema、样例、协议与迁移说明。

## 配置落位与合并

- 用户配置：`~/Library/Application Support/Woody/User/settings.json`、`keybindings.json`、`themes/`。
- 项目配置：项目根 `.woody/workspace.json`、`tasks.json`、`launch.json`、可选`keybindings.json`。workspace示例的`path:"."`相对项目根，不相对`.woody`子目录；外部多根workspace文件则相对workspace文件目录。
- 机器工具路径、已安装server版本与工具链fingerprint：App Support的机器状态；可分享配置引用logical selection ID，不写入本机SDK路径。
- recovery、session布局、输出日志：App Support的workspace状态；不写回工程配置。

普通settings按内置默认→插件默认→用户→工作区→语言专属覆盖；同一scope内后者覆盖前者。`languageOverrides`保存每个languageId的设置，`languageServices[].settings`只传递对应server配置。快捷键主动采用modal→用户→工作区→插件→默认的优先级，个人改绑优先，详见插件设计。热加载失败保留最后有效配置并定位错误。

示例的相对`$schema`面向仓库审阅；复制到`.woody`后由App提供本地schema映射，无需访问域名。tasks与launch是多语言模板目录，真实工程只选择适用条目；`app`、`./cmd/app`、board profile等不是已在Woody仓库存在的目标。插件示例同样没有伪造入口二进制或`.mjs`实现。

主题样例从[设计令牌](../docs/design/design-tokens.json)提取四组运行时颜色；字体、尺寸、动效不进入主题。增强对比的覆盖在设置层应用。语义token引用`syntax.*`，缺失时回退普通语法；不能把TextMate scope原样当成CodeMirror tag。上游主题出处与[MIT声明](../docs/design/licenses/one-dark-pro.txt)随设计保留。

## Schema之外的加载器约束

1. id唯一、插件贡献归属正确；provider/toolchain/command/theme引用已注册；文件与入口实际存在。纯声明包不能提供需要callback的命令/provider。
2. `when`只支持已定义的context keys和有限表达式，chord经键盘布局归一化；`disabled`只删除匹配key/command的低层绑定。
3. task依赖无环，prelaunch存在，artifact引用来自本次依赖闭包；service readiness、设备锁和toolchain匹配必须运行时验证。
4. workspace folderId有效，路径规范化；同一folder/language的provider选择不能歧义。
5. 插件额外setting和adapterConfig由其贡献schema继续校验，未知core字段/非法类型不能静默忽略。语法正确的provider options不等于工具接受这些参数。

[builtin-catalog.json](builtin-catalog.json)只是设计中预留的命名表，用于样例交叉检查；不证明能力已注册或实现。[设计检查脚本](../scripts/verify_design.py)覆盖schema、引用、DAG和文件链接，不代替上述运行验收。
