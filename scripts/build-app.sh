#!/bin/zsh
set -euo pipefail
project_dir="${0:A:h:h}"
configuration="${1:-release}"
cd "$project_dir"
if [[ ! -d Editor/node_modules ]]; then (cd Editor && bun install --frozen-lockfile); fi
(cd Editor && bun run build)
Runtimes/QuickJSHost/build.sh "$project_dir/.build/tools/woody-quickjs-host"
Runtimes/PTYHost/build.sh "$project_dir/.build/tools/woody-pty-host"
Extensions/build.sh
mkdir -p .build/tools
swift scripts/create-icon.swift "$project_dir/.build/tools/Woody.icns"
(cd Adapters/GDBMI && go build -trimpath -o "$project_dir/.build/tools/woody-gdb-dap" .)
swift build -c "$configuration"
binary_dir="$(swift build -c "$configuration" --show-bin-path)"
app_dir="${WOODY_APP_OUTPUT:-$project_dir/dist/Woody.app}"
mkdir -p "$app_dir/Contents/MacOS" "$app_dir/Contents/Resources/Extensions" "$app_dir/Contents/Resources/Tools"
mkdir -p "$app_dir/Contents/Resources/bin"
install -m 755 scripts/woody "$app_dir/Contents/Resources/bin/woody"
cp "$binary_dir/Woody" "$app_dir/Contents/MacOS/Woody"
cp .build/tools/woody-quickjs-host .build/tools/woody-gdb-dap .build/tools/woody-pty-host "$app_dir/Contents/MacOS/"
ditto "$binary_dir/Woody_WoodyApp.bundle" "$app_dir/Contents/Resources/Woody_WoodyApp.bundle"
for extension_dir in Extensions/woody.*(/N); do
  ditto "$extension_dir" "$app_dir/Contents/Resources/Extensions/${extension_dir:t}"
done
native_ts_dir="$HOME/Library/Application Support/Woody/Tools/typescript"
if [[ ! -x "$native_ts_dir/lib/tsc" ]]; then
  python3 scripts/fetch-typescript.py "$native_ts_dir"
fi
ditto "$native_ts_dir" "$app_dir/Contents/Resources/Tools/typescript"
cp scripts/Info.plist "$app_dir/Contents/Info.plist"
cp .build/tools/Woody.icns "$app_dir/Contents/Resources/Woody.icns"
rm -f "$app_dir/Contents/Resources/WoodyCowboy.icns"
python3 scripts/collect-licenses.py "$app_dir/Contents/Resources/Licenses"
cp "$(go env GOROOT)/LICENSE" "$app_dir/Contents/Resources/Licenses/Go.txt"
codesign --force --deep --sign - "$app_dir"
print "Built $app_dir"
