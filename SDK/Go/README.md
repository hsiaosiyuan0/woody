# Woody Go plugin SDK

The module `github.com/woody-editor/plugin-sdk/woody` uses only Go's standard library. Build a native executable and declare it under `runtime.entrypoints` in `woody-plugin.json`; do not use Go's shared-library plugin mechanism.

`woody.Serve(activate, deactivate)` handles framing, bidirectional requests, cancellation contexts and dispatch. `RegisterCommand` / `Register` return registration IDs; `Unregister` disposes them. `ReadDocument` and `ApplyEdits` use URI, expected version and UTF-16 offsets. Go rune indices are not UTF-16 offsets.

`Host.Call` exposes the shared Host API for tasks, settings, language/build/debug resolvers and workspace operations. Handlers receive `context.Context`; long work should check cancellation. Print diagnostics to stderr or use `Host.Output`, never stdout.

A complete working example is `Extensions/woody.go-tools`; `Extensions/build.sh` builds it for the current Mac architecture. Its `go.mod` uses a local replace directive for development. SDK versions can be published independently of Woody's Swift toolchain because the ABI is stdio JSON-RPC.

Declare a toolbar or status bar item in `contributes.menus`. A command may update the same item with `host.UpdateBarItem(ctx, "statusBar", "file-count", woody.Object{"title": "3 files"})`. The call accepts `title`, `tooltip`, `icon`, `visible`, and `enabled`. The item ID is local to its plugin and bar. [Runnable status bar example](../Examples/workspace-count)
