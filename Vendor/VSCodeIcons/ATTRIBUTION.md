# VSCode Icons

The file and folder artwork is by the vscode-icons team and its contributors.
Woody bundles 1,496 original SVGs used by the default and light variants of
[vscode-icons v13.0.0](https://github.com/vscode-icons/vscode-icons/releases/tag/v13.0.0),
revision `866d4f48701ba71e39d309e9e519bcf2eaf1c3e2`.

The [upstream license notice](https://github.com/vscode-icons/vscode-icons/blob/v13.0.0/README.md#license)
licenses the source under MIT and the icons under CC BY-SA 4.0. Branded icons
retain their respective copyright licenses. The license texts are included
alongside this notice.

`theme.json` derives from the release theme and the pinned
[language associations](https://github.com/vscode-icons/vscode-icons/blob/866d4f48701ba71e39d309e9e519bcf2eaf1c3e2/src/iconsManifest/languages.ts).
Woody adds associations for `Makefile`, `.cc`, `.cxx`, and Ninja build artifacts.
The SVG files are copied byte-for-byte into `Sources/WoodyApp/Resources/Editor/vscode-icons`.

To reproduce the import from the official VSIX and the linked language file:

```sh
python3 scripts/import-vscode-icons.py /path/to/vscode-icons-13.0.0.vsix /path/to/languages.ts
```
