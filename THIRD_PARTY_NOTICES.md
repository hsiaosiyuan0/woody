# Third-party software

Woody includes the following third-party components. Their notices are copied to
`Woody.app/Contents/Resources/Licenses` by `scripts/build-app.sh`.

| Component | Version | License / upstream |
|---|---|---|
| CodeMirror 6, Lezer and browser support modules | Pinned in `Editor/bun.lock` | MIT; https://codemirror.net/ |
| Marked | Pinned in `Editor/bun.lock` | MIT and bundled notices in `Licenses/marked.txt` · https://github.com/markedjs/marked |
| DOMPurify | Pinned in `Editor/bun.lock` | Apache-2.0 or MPL-2.0 · https://github.com/cure53/DOMPurify |
| xterm.js and Fit addon | Pinned in `Editor/bun.lock` | MIT; https://github.com/xtermjs/xterm.js |
| Solar icons by 480 Design / Damir Tuarshe | 44 SVG subset, revision `44017167688b49109d88ae6a98979b23d8950db0` | CC BY 4.0; https://github.com/480-Design/Solar-Icon-Set |
| VSCode Icons by the vscode-icons team and contributors | 13.0.0 | MIT theme data, CC BY-SA 4.0 icons, respective licenses for branded icons; https://github.com/vscode-icons/vscode-icons |
| QuickJS | 2026-06-04 | MIT; https://bellard.org/quickjs/ |
| One Dark Pro theme | Tokens and source attribution in `Extensions/woody.theme` | MIT; https://github.com/Binaryify/OneDark-Pro |
| Native TypeScript | 7.0.2 | Apache-2.0; https://github.com/microsoft/typescript-go |

Native TypeScript's `LICENSE` and `NOTICE.txt` remain alongside its executable
and standard library in `Contents/Resources/Tools/typescript`. The native Go
executables include the Go runtime; its BSD notice is included in `Licenses`.
External language servers, compilers, debuggers and ESP-IDF remain separately
installed tools and retain their own licenses.

Solar's original SVGs, per-icon source URLs and SHA-256 hashes are preserved in
`Vendor/Solar`. Embedded icons replace fixed black paint with `currentColor`;
their geometry is unchanged. The full CC BY 4.0 license and attribution are
included in the app's `Licenses/Solar.txt` and `Licenses/Solar-Attribution.md`.

VSCode Icons artwork is bundled as original SVG files. The theme associations,
source revision, and attribution are documented in `Vendor/VSCodeIcons`. The
app includes the two license texts and `Licenses/VSCodeIcons-Attribution.md`.

## Woody

Required Notice: Copyright 2026 hsiaosiyuan0 (https://github.com/hsiaosiyuan0/woody)

Woody's original code is licensed under the PolyForm Noncommercial License 1.0.0.
The repository includes the full terms in `LICENSE`. The built application includes
them in `Contents/Resources/Licenses/Woody.txt`. Third-party components and artwork
retain their respective licenses.
