# QuickJS extension helper

This executable embeds the actual [QuickJS C engine](https://bellard.org/quickjs/), pinned to 2026-06-04. The archive URL and SHA-256 are in `Vendor/QuickJS/UPSTREAM.txt`; its MIT notice remains beside the source.

`build.sh [output]` compiles a native macOS14+ executable. Default output is `.build/tools/woody-quickjs-host`; the application bundle places it beside the Woody executable. The helper does not link QuickJS's `std` / `os` library, Node, a browser, or an HTTP server.

One helper hosts multiple independent plugin heaps. Each receives standard ES modules, `woody:host`, async Host RPC, console forwarding and owned timers. Heap allocation is limited to 32MiB per instance; synchronous jobs have a 50ms interrupt budget. These limits are engine limits, not a claimed process-footprint benchmark. Source modules are used directly, avoiding engine-version-bound bytecode packages.

After building the helper and `Extensions/build.sh`, run `smoke.sh` to exercise both real QuickJS and Go processes through the same Swift PluginManager. Its document adapter is a fixture; the check proves wire/runtime integration, not the application's WebKit editing behavior.

Stdout is exclusively Content-Length-framed JSON-RPC. Stderr is diagnostic output. The Swift host owns filesystem access, document versions, task execution and process cleanup.
