# Woody

**English** · [简体中文](README.zh-CN.md)

> Build the editor you want, one feature at a time.

Woody is a macOS code editor for C, C++, Swift, Go, Python, and TypeScript. It comes with a terminal, build tasks, and a debugger. Want a command for the edits you repeat every day, or a way to run your own toolchain? Give your LLM a plugin from this repo as a starting point and describe what you'd like to add.

![The Woody debugger on macOS](docs/screenshots/woody-debug.png)

## Add a command of your own

Suppose you often turn a few lines of development notes into a checklist. Open the Woody repository in your coding assistant and try this prompt.

> Use `Extensions/woody.quickjs-tools` as a starting point for a Woody plugin. Add a “Turn into checklist” command to the command palette. Turn each nonempty line in the selection into a Markdown task, keeping its indentation. One press of ⌘Z should undo the whole edit.

Install the generated plugin folder from **Settings → Extensions**. Select a few lines in the editor and press `⌘⇧P` to run your command. The QuickJS sample is a good starting point for editing commands. You can also write plugins in Go, or follow the build and debug example to connect your own compiler and debugger. [QuickJS editing plugin](Extensions/woody.quickjs-tools) · [Go SDK](SDK/Go/README.md) · [Build and debug plugin](SDK/Examples/native-provider/README.md)

## Using Woody

Press `⌘⇧O` to open a project folder, `⌘O` to open a file, `⌘P` for Quick Open, or `⌘⇧P` for the command palette. The editor supports split panes with shared undo history, find and replace, code folding, and incremental saves. Press `⌘B` to build or `F5` to start or continue debugging. Click beside a line number to set a breakpoint. When execution pauses, the debug sidebar shows the call stack, scopes, and variables.

- **Language support** comes from clangd for C and C++, SourceKit-LSP for Swift, pylsp for Python, and gopls for Go. The app bundles native TypeScript 7.0.2. Open **Settings → Tools** to check availability, install supported tools, or set an executable path. Woody uses the selected Xcode toolchain for Swift, clangd, and LLDB and finds larger SDKs in your local installation.
- **Build tasks** recognize CMake, SwiftPM, Go, Python, TypeScript, and single-file projects. Define tasks in `.woody/tasks.json` and launch configurations in `.woody/launch.json`. The debugger can launch the executable produced by a build task. Native debugging uses LLDB-DAP, Python uses debugpy, and Go uses Delve. TypeScript support covers editing and builds.
- **The terminal** connects xterm.js to a zsh login shell and supports input, paste, Ctrl-C, resize, and restart. Interactive tasks, programs, debug targets, and the shell have separate sessions. **Build** shows build logs and **Debug Console** shows debugger messages. The editor, file tree, tabs, and terminal have context menus. Hover cards render Markdown and code signatures.
- **ESP-IDF projects** can use an SDK that Woody detects locally or one you choose in **ESP-IDF → Select SDK**. Select a chip, serial port, and OpenOCD board in the sidebar to configure, build, flash, monitor, or debug a project. The integration supports menuconfig and GDB/OpenOCD. The serial monitor appears in ESP projects. Flashing requires a connected device, and hardware breakpoints require JTAG. The SDK toolchain supplies the Xtensa and RISC-V tool paths.
- **Themes and shortcuts** live in Settings (`⌘,`). In **Appearance**, import or edit a JSON theme. In **Keybindings**, edit a binding, inspect its source and conflicts, then apply your changes. User bindings take precedence, followed by workspace bindings, plugin bindings, and defaults. Shortcuts can use `when` conditions and two-stroke sequences.
- **Plugins** can be installed, enabled, disabled, or uninstalled in **Settings → Extensions**, where you can also run their commands. The bundled QuickJS plugin adds file headers and transforms selections. The Go plugin inserts timestamps and reports document statistics. Theme packs are declarative. [Bundled extensions](Extensions) · [QuickJS host](Runtimes/QuickJSHost/README.md)

User settings live in `~/Library/Application Support/Woody/User`. Workspace overrides go in `.woody/workspace.json`. Woody installs Python tools and the Python debugger in a managed directory. TypeScript reads existing types from `node_modules/@types` with automatic npm type acquisition disabled.

## Build from source

On macOS 14 or later, install Xcode with Swift 6, Go, Bun, and Python 3. The repository includes the QuickJS source. The first build installs the editor dependencies and downloads the native TypeScript tools if needed.

```sh
git clone https://github.com/hsiaosiyuan0/woody.git
cd woody
scripts/build-app.sh release
open dist/Woody.app
```

For a development build, use `scripts/build-app.sh debug`. The script builds the Go plugin for your architecture, the QuickJS and PTY helpers, and the Go DAP/MI adapter. It bundles the resources and license notices, then signs the app locally.

## Verification

The recorded checks cover completion, go-to-definition, hover, formatting, rename, and diagnostics across all six languages. They also cover Python and Go debugging, an ESP-IDF build for Xtensa, and breakpoints, variable inspection, and stepping on an ESP32 in QEMU. The UI checks exercise clipboard commands, terminal input, output isolation, breakpoint clicks, F5, and LLDB. The hover checks cover placement and drawing, including displaying a signature once while preserving the documentation and distinct overloads. [Test plan and results (Chinese)](docs/07-delivery-plan.md) · [Implementation status](planning/implementation-status.md) · [UI checks](planning/results/solar-refinement.json) · [Workbench checks](planning/results/web-workbench.json)

```sh
scripts/run-app-smoke.sh                   # Packaged app, editing, plugins, build, and LLDB
Fixtures/run-interactive-terminal-smoke.sh # Login zsh, Unicode, resize, Ctrl-C, and cleanup
Fixtures/run-build-debug-smoke.sh --matrix # C, C++, and SwiftPM build and debug sessions
Fixtures/run-language-debug-smoke.sh       # Requires debugpy and Delve
Runtimes/QuickJSHost/smoke.sh              # QuickJS and Go plugin lifecycles
scripts/run-app-benchmark.sh               # Release footprint and editing measurements
```

The default app smoke test needs an unlocked, visible desktop to check hover placement, stacking, and drawing. On a locked desktop, use `scripts/run-app-smoke.sh --allow-occluded` for functional checks. The report marks the visual checks as untested. Performance reports distinguish the host, WebKit, and tool processes, and measure edit CPU time separately from the delay to the next animation frame. WebKit pauses animation frames on a locked screen. Each benchmark uses a fresh output directory, and the recorded timing baseline applies to the binary measured.

Rime text input, candidate selection, and single-step undo were checked manually on an earlier build. The app checks also cover native Unicode input and undo. Physical ESP32 flashing and JTAG, builds with the RISC-V toolchain, and end-to-end keystroke-to-display latency still need verification.

## Codebase

Woody runs CodeMirror 6 locally in a WKWebView hosted by AppKit. The workbench uses Solar icons, the file tree and tabs use VSCode Icons, and the default theme is One Dark Pro. Go and QuickJS plugins run outside the app process. The app icon depicts a chestnut-colored stag beetle on maple growth rings. [App artwork](Assets/AppIcon/README.md) · [Solar credits](Vendor/Solar/ATTRIBUTION.md) · [VSCode Icons credits](Vendor/VSCodeIcons/ATTRIBUTION.md)

| Area | Source |
|---|---|
| Windows, files, processes, settings, themes, and shortcuts | [Sources/WoodyApp](Sources/WoodyApp) |
| Documents, language services, tasks, debugging, and extensions | [Sources/WoodyCore](Sources/WoodyCore) |
| Split editor panes in a single WebView | [editor.ts](Editor/src/editor.ts) |
| Workbench, context menus, hover cards, and terminal | [workbench.ts](Editor/src/workbench.ts) · [editor-interactions.ts](Editor/src/editor-interactions.ts) · [terminal.ts](Editor/src/terminal.ts) |
| ESP32 DAP to GDB/MI adapter | [Adapters/GDBMI](Adapters/GDBMI) |
| Protocols, configuration examples, and fixtures | [Contracts (Chinese)](contracts/README.md) · [Fixtures](Fixtures) |
| Design baseline and performance targets | [Delivery plan (Chinese)](docs/07-delivery-plan.md) |
| Third-party notices | [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) |

## License

Woody's original code is available under **PolyForm Noncommercial 1.0.0**. You can use, modify, and share Woody for noncommercial purposes. Commercial use, including selling Woody or a modified version, requires separate permission. When sharing a copy, include the license text or its URL and keep the required copyright notice. Third-party components and artwork retain their respective licenses. [Woody license](LICENSE) · [Copyright and third-party notices](THIRD_PARTY_NOTICES.md)
