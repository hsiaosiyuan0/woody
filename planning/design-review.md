# 本轮设计交付检查

日期：2026-11-25（Asia/Shanghai）。范围：产品与方案设计；应用实现和运行验收未开始。

## 已完成的交付

产品/交互、SwiftUI/CM6与文档增量架构、Go/QuickJS插件平台、六类语言LSP、解耦build/debug与LLDB、ESP-IDF/GDB/OpenOCD、默认OneDarkPro设计、性能预算、实现拆分与逐条要求映射均已落入仓库。包含可编辑SVG及其1440×960 PNG、七份JSON Schema、九份设计样例、EditorBridge协议和统一检查脚本。

设计由产品UX、插件平台、构建调试三个并行代理与主代理分工完成，最后交叉核对：TaskPlan / BuildArtifact / ToolchainSnapshot、host分配runId、快捷键层级、任务PTY、配置版本、热缓存与日志预算。补齐了ESP32架构边界、TS自动npm获取风险和跨窗口文档所有权，相关决定已写入方案。

## 检查结果

- `uv run --no-project --with-requirements scripts/requirements-design.txt python3 scripts/verify_design.py`：通过。解析全部JSON，校验七份Draft2020-12 schema及九份样例；核对任务DAG/prelaunch闭包、provider/command/toolchain引用、when语法、主题与设计token一致、所有本地Markdown链接及SVG/PNG结构。
- `rsvg-convert`生成的PNG已通过实际图片查看；修正断点pending空心标记并复核布局、文字与面板无裁切/重叠。
- Git暂存内容的空白错误检查通过；初始设计提交后检查工作树状态。

检查仅涵盖当前设计文件。manifest入口资源刻意不附假binary/脚本，样例不可安装；没有声称验证插件加载器、实际LSP能力或工具参数。没有运行App单测、性能profile、编译/LLDB会话、ESP32烧录或JTAG；性能结果模板保持`not-run`和null。

## 下一阶段的真实门槛

P0先证明WK字体、IME、两栏undo、增量save和真实footprint；P2补全各语言工具版本与fixture；P3完成真实DAP主机调试；P4完成两种ESP32架构的板卡验证。详细门槛在交付计划，不能用本轮设计检查结果替代。
