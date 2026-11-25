# Third-party software

Woody includes the following third-party components. Their notices are copied to
`Woody.app/Contents/Resources/Licenses` by `scripts/build-app.sh`.

| Component | Version | License / upstream |
|---|---|---|
| CodeMirror 6, Lezer and browser support modules | Pinned in `Editor/bun.lock` | MIT; https://codemirror.net/ |
| xterm.js and Fit addon | Pinned in `Editor/bun.lock` | MIT; https://github.com/xtermjs/xterm.js |
| QuickJS | 2026-06-04 | MIT; https://bellard.org/quickjs/ |
| One Dark Pro theme | Tokens and source attribution in `Extensions/woody.theme` | MIT; https://github.com/Binaryify/OneDark-Pro |
| Native TypeScript | 7.0.2 | Apache-2.0; https://github.com/microsoft/typescript-go |

Native TypeScript's `LICENSE` and `NOTICE.txt` remain alongside its executable
and standard library in `Contents/Resources/Tools/typescript`. The native Go
executables include the Go runtime; its BSD notice is included in `Licenses`.
External language servers, compilers, debuggers and ESP-IDF remain separately
installed tools and retain their own licenses.

This file does not assign an open-source license to Woody's own source code.
