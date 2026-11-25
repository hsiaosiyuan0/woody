# Editor Bridge v1

状态：设计契约，没有 bridge 实现。适用 Swift Host ↔ WKWebView 中的 Woody editor module；不用于插件 stdio、LSP 或 DAP。

## 传输与会话

Web → Swift 使用 `window.webkit.messageHandlers.woody.postMessage(value)`；Swift → Web 使用 `callAsyncJavaScript` 的 arguments 调用已加载模块。双方传普通 JSON-compatible 对象，不执行来自文本、插件或配置的拼接脚本。Host 在引导 editor module 时以结构化参数传入 windowId/editorEpoch，随后建立一次 hello/ready，再打开文档。

公共信封：

```typescript
type Envelope = {
  protocolVersion: 1;
  windowId: string;
  editorEpoch: string;           // 每次 page / renderer 重建更新
  messageId: string;             // 单方向唯一
  kind: string;
  requestId?: string;            // 需要响应的操作
  payload: object;
};
type Change = {from: number; to: number; insert: string}; // UTF-16 offsets, [from,to)
type Versioned = {documentId: string; version: number};
```

这是 TypeScript 表达的接口文档，不是 Node 依赖。UTF-8 只描述 wire JSON 字节编码；文本 offset 为 UTF-16。version 是 JSON safe integer，从 1 单调递增；一次 renderer 接管使用宿主提供的下一版本，epoch 另作防旧消息依据。

## 消息表

| kind | 方向 | payload / 结果 |
|---|---|---|
| `editor.hello` | Web → Host | moduleVersion / protocolVersion / maxVisiblePanes / positionEncoding |
| `editor.ready` | Host → Web | windowId / editorEpoch / theme / resolved local keymap / limits |
| `document.openBegin` | Host → Web | documentId / initialVersion / encoding / eol / byteLength / transferId |
| `document.openChunk` | Host → Web | transferId / chunkIndex / text；有序 chunk，每块目标 ≤256KiB UTF-8；不能拆 Unicode surrogate pair |
| `document.openCommit` | Host → Web | transferId / documentId / initialVersion / checksum / paneId / savedSelection |
| `document.opened` | Web → Host | documentId / version / transferId / success；校验完成后才允许输入 |
| `document.changeBatch` | Web → Host | documentId / transactions[]，每项 baseVersion / version / changes[] |
| `document.ack` | Host → Web | documentId / acceptedVersion / recoveryDurableVersion? |
| `document.resyncRequest` | 任一方向 | documentId / expectedVersion / actualVersion / reason |
| `document.snapshot*` | Web → Host | 协商的同类 begin/chunk/commit；只在恢复缺口/降冷时发全文 |
| `document.applyEdits` | Host → Web | documentId / expectedVersion / edits[] / undoGroupId / origin |
| `document.applyResult` | Web → Host | requestId / applied / version? / error?；成功事务仍只经 changeBatch 发文本 |
| `document.saveBarrier` | Web → Host | documentId / targetVersion；该消息前 flush 所有文字变更 |
| `document.saved` | Host → Web | documentId / savedVersion / diskRevision / error? |
| `document.detach` | Host → Web | documentId / afterDurableVersion；doc 无可见 pane且checkpoint完成后回收状态 |
| `editor.stateSummary` | Web → Host | paneId / documentId / version / selection / cursorLine / cursorColumn / dirty；最多30Hz，dirty边沿立即发 |
| `editor.context` | 任一方向 | context key 的小增量与 revision；不包含全文 |
| `editor.command` | 任一方向 | commandId / arguments / paneId / contextRevision；本地编辑命令不逐键跨桥 |
| `editor.present` | Host → Web | completions/hover/diagnostics/decorations，附 documentId/version/providerGeneration |
| `editor.configure` | Host → Web | theme/font/keymap/feature compartment 差异 |
| `editor.error` | 任一方向 | code / requestId? / documentId? / currentVersion? / reason |

`document.snapshot*` 的 checksum 算法选 SHA-256 over normalized UTF-8；用于校验传输与快照一致性，不做文件身份或内容扫描平台。大文本 transfer 同时最多一个，控制消息可穿插。初始加载未 commit 不公开半篇文档给 LSP 或 Save。

## 变更例子与约束

```json
{
  "protocolVersion": 1,
  "windowId": "window-a",
  "editorEpoch": "epoch-3",
  "messageId": "e:88",
  "kind": "document.changeBatch",
  "payload": {
    "documentId": "doc-a",
    "transactions": [
      {"baseVersion": 41, "version": 42, "changes": [{"from": 12, "to": 12, "insert": "🙂"}]},
      {"baseVersion": 42, "version": 43, "changes": [{"from": 14, "to": 14, "insert": "\n"}]}
    ]
  }
}
```

上述第二个 range 相对 v42，`🙂` 长度为 2。native 镜像只从 v41 顺序应用到 v43，然后 ACK v43。每项的多个 ranges 相对该项同一 base，升序且不重叠，可倒序应用或用 ChangeSet 等价算法。镜像收到已接受的重复 version 可重发 ACK；遇到同版本但内容不一致返回 `ProtocolMismatch` 并重同步，不重复插入。

协议不承诺 WK 生命周期结束后消息会自动送达。待发文字留在 editor queue，ACK 之前不释放；durable ACK 之前不允许 dirty 降冷。控制请求带 requestId、默认10s超时，文档加载/恢复由独立 operation 与进度管理。重建 epoch 后清理旧请求和表现缓存。

错误码：`VersionMismatch`、`EpochMismatch`、`DocumentMissing`、`TransferIncomplete`、`CompositionActive`、`ReadOnly`、`IOFailure`、`ProtocolMismatch`。错误是响应，不能只写 console。格式化/rename 在 composition 活跃时延后，重算 expectedVersion 后再提交。

## 正确性验收（待实现）

1. 随机分割/合并有序 change batches 后 mirror 文本、UTF-16 length 与 CM 一致；包含 emoji、中文、CRLF 导入和多光标。
2. v42 save 的同时继续输入至 v43，只将 v42 标 saved，v43 保持 dirty。
3. 旧 epoch ACK、重复 batch、缺失 version 和双栏同步均不造成双次编辑。
4. 原生格式化与本地输入竞争时 stale edit 被拒绝；IME 组合过程不被中断。
5. renderer 终止恢复到最后 native checkpoint，界面准确显示恢复位置；不以正常重载证明崩溃恢复通过。

这些验证应围绕协议实现集中完成，不生成逐字段 getter/setter 单测。
