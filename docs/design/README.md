# Woody 界面设计资产

本目录是可审阅的静态产品设计，不是已运行的 SwiftUI / CodeMirror 应用。设计图中的设备、日志、断点和构建结果是演示内容。

| 文件 | 用途 |
| --- | --- |
| [woody-workspace.svg](woody-workspace.svg) | 可编辑的矢量主工作区设计，1440 × 960；文字与区域可独立调整 |
| [woody-workspace.png](woody-workspace.png) | 由同一 SVG 渲染的静态预览，便于直接查看 |
| [design-tokens.json](design-tokens.json) | 主题、字体、尺寸、语义色和动效候选令牌，供 SwiftUI 与 CodeMirror 同步映射 |

默认 One Dark Pro。语法色与编辑背景参考[官方主题](https://github.com/Binaryify/OneDark-Pro/blob/master/themes/OneDark-Pro.json)，原生壳层根据语义令牌适配。编辑背景、正文、选择、caret、line highlight 与常用语法色已对照源文件；工作区 UI 层新增焦点、诊断、面板等语义色，并把 gutter 前景提高到 `#7F848E`，不是完整移植上游每一条 TextMate scope。`contrastEnhancedOverrides` 是用户可选覆盖，默认不生效。

系统 UI 字体与 SF Mono / Menlo 代码字体均本地加载。SVG 中使用本机可用字体回退；最终应用仍需检查 Retina、系统缩放和中英文混排。

图中显示 ESP-IDF 开发上下文：左侧文件树、中央两分栏、右上目标与操作、底部 Build / Problems / Debug / Serial，以及无需抢焦点的语言状态。当前 Build 页是纯输出；交互任务与 Serial 中的 `idf.py monitor` 使用任务专用托管 PTY，首版不提供通用 shell 终端。实际首版默认单栏；两栏是用户主动拆分后的状态。图中不展示所有设置与失败场景，交互、缺失工具链、快捷键冲突、输入法与大文件规则以[产品设计](../01-product-and-ux.md)为准。

重新生成预览（需要本机已安装 `librsvg`，不会打开浏览器）：

```sh
rsvg-convert -o docs/design/woody-workspace.png docs/design/woody-workspace.svg
```

本轮校验范围为 JSON 解析、SVG XML 解析与静态 PNG 视觉检查。静态设计不能证明实际输入延迟、SwiftUI 视图更新成本、CodeMirror 滚动帧率或进程内存；这些指标在后续原型中测量。
