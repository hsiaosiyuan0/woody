# 插件 Manifest 示例

这里是设计用结构示例，受 [plugin-manifest.schema.json](../../plugin-manifest.schema.json) 约束；不是已实现、可安装的插件包。可执行入口路径和资源路径用于说明分发结构，此目录没有对应 Mach-O、QuickJS SDK 或运行中的 Host。

- [QuickJS 示例](quickjs/woody-plugin.json)：按命令激活，注册命令与原生 tree 数据源，带条件快捷键。
- [Go 示例](go/woody-plugin.json)：按 provider/工程识别激活，独立可执行插件注册 Ninja task/build provider。
- [纯声明示例](declarative/woody-plugin.json)：主题与快捷键；不启动插件运行时。

运行模型、回调注册和取消语义见 [插件设计](../../../docs/03-plugin-platform.md)。如果后续实现样例，应补齐入口、资源及端到端执行证据，再将样例标为可运行。
