<p align="center">
  <a href="Assets/AppIcon/README.md"><img src="Assets/AppIcon/woody.png" width="128" height="128" alt="Woody app icon, a stag beetle resting on maple growth rings"></a>
</p>

<h1 align="center">Woody</h1>

<p align="center">
  <strong>Build the editor you want, one feature at a time.</strong><br>
  A working macOS editor you can adapt with your own LLM.
</p>

<p align="center">
  <a href="#why-woody">The idea</a> &nbsp;·&nbsp; <a href="#build-from-source">Quick start</a> &nbsp;·&nbsp; <a href="#add-a-command-of-your-own">Write a plugin</a> &nbsp;·&nbsp; <a href="README.zh-CN.md">简体中文</a>
</p>

<p align="center">
  <a href="docs/screenshots/woody-debug.png"><img src="docs/screenshots/woody-debug-detail.png" width="860" alt="Woody paused in a C function, with the call stack, local variables, and active breakpoint visible"></a>
</p>
<p align="center">
  <a href="docs/screenshots/woody-debug.png">Full debugger view</a> &nbsp;·&nbsp; <a href="docs/screenshots/woody-workbench.png">Project explorer</a> &nbsp;·&nbsp; <a href="docs/screenshots/woody-hover.png">Symbol hover</a>
</p>

## Why Woody

What belongs in your IDE depends on the work you do. Turn a repeated edit into a QuickJS or Go plugin, wire in the compiler your project needs, or change a theme or keybinding to suit your habits. That's what we mean by KISS. An editor should save you more time than it takes to learn and configure.

The macOS app here is one working example of that idea. CodeMirror 6 handles editing. The native host opens files and runs tools. To adapt Woody to your platform, ask your own LLM to trace one operation, such as opening a file, from the host into the editor. That gives you a concrete place to start. [macOS host bridge](Sources/WoodyApp/EditorController.swift) · [Editor code](Editor/src/editor.ts)

## Build from source

On **macOS 14 or later**, install Xcode with Swift 6, Go, Bun, and Python 3.

```sh
git clone https://github.com/hsiaosiyuan0/woody.git
cd woody
scripts/build-app.sh release
open dist/Woody.app
```

The first build installs editor dependencies and fetches native TypeScript if needed. QuickJS ships in the repository. For a development build, replace `release` with `debug`.

### Open Woody from the terminal

In Woody, press `⌘⇧P` and run **Install 'woody' Command in PATH**. This links the launcher to `~/.local/bin/woody`. Run the command again if you move `Woody.app`. If your shell cannot find `woody`, add `export PATH="$HOME/.local/bin:$PATH"` to your shell profile.

```sh
woody                      # Open or focus the app
woody .                    # Open the current folder as a workspace
woody README.md "notes/Release plan.md"
```

You can pass one folder and several existing files together. For example, `woody . README.md` opens the project and selects its README in the same window.

## Add a command of your own

Suppose you keep turning development notes into checklists. Open this repository in your coding assistant and give it a task.

> Use `Extensions/woody.quickjs-tools` as a starting point. Add a “Turn into checklist” command that turns each nonempty line in the selection into a Markdown task. Preserve indentation and make the whole edit undoable with one press of ⌘Z.

Install the plugin folder in **Settings → Extensions**. Select a few lines, press <kbd>⌘</kbd> <kbd>⇧</kbd> <kbd>P</kbd>, and run **Turn into checklist**. For a different kind of extension, start with the Go SDK or the compiler and debugger example. [QuickJS editing plugin](Extensions/woody.quickjs-tools) · [Go SDK](SDK/Go/README.md) · [Build and debug plugin](SDK/Examples/native-provider/README.md)

## Using Woody

| Workflow | In the workbench |
| --- | --- |
| Edit | Use completion, definitions, and diagnostics in C, C++, Swift, Go, Python, and TypeScript. Find files with <kbd>⌘P</kbd> or edit in split panes. |
| Write Markdown | Right-click a Markdown tab or its editor and choose **Show Markdown Preview**, or press <kbd>⌘⇧V</kbd>. The preview updates as you type, including fenced code, tables, task lists, and project images. |
| Build and debug | Press <kbd>⌘B</kbd> to build. Click beside a line number to set a breakpoint, then press <kbd>F5</kbd> to inspect the stack and variables. |
| Use a terminal | Run an interactive zsh session alongside build logs and debugger output. |
| Work with ESP32 | Select a chip and serial port, then build, flash, or monitor an ESP-IDF project from the sidebar. |

<details>
<summary><strong>Tools, configuration, and shortcuts</strong></summary>

Press `⌘⇧O` to open a project folder, `⌘O` to open a file, `⌘P` for Quick Open, or `⌘⇧P` for the command palette. The editor supports split panes with shared undo history, find and replace, code folding, and incremental saves. Press `⌘B` to build or `F5` to start or continue debugging. Click beside a line number to set a breakpoint. When execution pauses, the debug sidebar shows the call stack, scopes, and variables.

- **Language support** comes from clangd for C and C++, SourceKit-LSP for Swift, pylsp for Python, and gopls for Go. The app bundles native TypeScript 7.0.2. Open **Settings → Tools** to check availability, install supported tools, or set an executable path. Woody uses the selected Xcode toolchain for Swift, clangd, and LLDB and finds larger SDKs in your local installation.
- **Build tasks** recognize CMake, SwiftPM, Go, Python, TypeScript, and single-file projects. Define tasks in `.woody/tasks.json` and launch configurations in `.woody/launch.json`. The debugger can launch the executable produced by a build task. Native debugging uses LLDB-DAP, Python uses debugpy, and Go uses Delve. TypeScript support covers editing and builds.
- **The terminal** connects xterm.js to a zsh login shell and supports input, paste, Ctrl-C, resize, and restart. Interactive tasks, programs, debug targets, and the shell have separate sessions. **Build** shows build logs and **Debug Console** shows debugger messages. The editor, file tree, tabs, and terminal have context menus. Hover cards render Markdown and code signatures.
- **ESP-IDF projects** use a locally detected SDK. To choose one yourself, press `⌘⇧P` and run **Select ESP-IDF SDK…**. Select a chip, serial port, and OpenOCD board in the sidebar to configure, build, flash, monitor, or debug a project. The integration supports menuconfig and GDB/OpenOCD. The serial monitor appears in ESP projects. Flashing requires a connected device, and hardware breakpoints require JTAG. The SDK toolchain supplies the Xtensa and RISC-V tool paths.
- **Themes and shortcuts** are in **Woody → Settings…** (`⌘,`). In **Appearance**, import or edit a JSON theme. In **Keybindings**, edit a binding, inspect its source and conflicts, then apply your changes. User bindings take precedence, followed by workspace bindings, plugin bindings, and defaults. Shortcuts can use `when` conditions and two-stroke sequences.
- **Plugins** can be installed, enabled, disabled, or uninstalled in **Settings → Extensions**, where you can also run their commands. The bundled QuickJS plugin adds file headers and transforms selections. The Go plugin inserts timestamps and reports document statistics. Theme packs are declarative. [Bundled extensions](Extensions) · [QuickJS host](Runtimes/QuickJSHost/README.md)
- **Workspace toolbar and status bar** items can come from plugins. Declare an action or a readout on either side with `contributes.menus`, and use `when` to show it for specific files or workspace states. QuickJS and Go plugins can change the text, icon, tooltip, visibility or enabled state at runtime. [QuickJS toolbar example](SDK/Examples/native-provider) · [Go status bar example](SDK/Examples/workspace-count)

User settings live in `~/Library/Application Support/Woody/User`. Workspace overrides go in `.woody/workspace.json`. Woody installs Python tools and the Python debugger in a managed directory. TypeScript reads existing types from `node_modules/@types` with automatic npm type acquisition disabled.

</details>

## Developer reference

<details>
<summary><strong>Source map and architecture</strong></summary>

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

For a development build, use `scripts/build-app.sh debug`. The script builds the Go plugin for your architecture, the QuickJS and PTY helpers, and the Go DAP/MI adapter. It bundles the resources and license notices, then signs the app locally.

</details>

<details>
<summary><strong>Test commands, results, and limits</strong></summary>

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

</details>

## License

Woody's original code is available under **PolyForm Noncommercial 1.0.0**. You can use, modify, and share Woody for noncommercial purposes. Commercial use, including selling Woody or a modified version, requires separate permission. When sharing a copy, include the license text or its URL and keep the required copyright notice. Third-party components and artwork retain their respective licenses. [Woody license](LICENSE) · [Copyright and third-party notices](THIRD_PARTY_NOTICES.md)
