# Native GDB DAP adapter

`go build -o woody-gdb-dap .` builds a stdio DAP executable without Node or third-party Go modules. Woody packages it beside its app executable.

The adapter launches the selected GDB with MI2, loads symbols, attaches to an OpenOCD endpoint, applies optional `gdbInitFiles` / `setupCommands`, and maps source breakpoints, execution control, threads, stack frames, scoped/paged variables and expressions. DAP and MI have separate parsers; variable references expire at each stop/resume. The host owns OpenOCD, device selection, flash, process cleanup and build-artifact provenance.

Launch/attach arguments: `gdb`, `program`, `cwd`, `target` (for example `127.0.0.1:3333`), `resetOnConnect`, `continueOnAttach`, `stopOnEntry`, `args`, `env`, `gdbInitFiles`, `setupCommands`. It also supports a local GDB launch or attach by `processId`.

Register/SVD views, reverse execution, data breakpoints and RTOS-specific views are not advertised. Physical ESP32 validation requires an installed matching Espressif toolchain, OpenOCD profile and JTAG-capable board; successful compilation is not hardware verification.
