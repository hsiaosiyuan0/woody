#!/bin/zsh
set -euo pipefail
project_dir="${0:A:h:h}"
app_bundle="${WOODY_APP_BUNDLE:-$project_dir/dist/Woody.app}"
extra_arguments=()
for argument in "$@"; do
  case "$argument" in
    --native-ime) extra_arguments+=(--smoke-native-ime) ;;
    --allow-occluded) extra_arguments+=(--smoke-allow-occluded) ;;
    --markdown) extra_arguments+=(--smoke-markdown-only) ;;
    --workbench) extra_arguments+=(--smoke-workbench-only) ;;
    *) print -u2 "Unknown smoke option: $argument"; exit 2 ;;
  esac
done
work_dir="$(mktemp -d /tmp/woody-app-smoke.XXXXXX)"
mkdir -p "$work_dir/project"
cp "$project_dir/Fixtures/native/main.c" "$project_dir/Fixtures/native/CMakeLists.txt" "$work_dir/project/"
ditto "$project_dir/Fixtures/native/.woody" "$work_dir/project/.woody"
mkdir -p "$work_dir/project/.woody/extensions"
ditto "$project_dir/SDK/Examples/native-provider" "$work_dir/project/.woody/extensions/native-provider"
if (( ${extra_arguments[(I)--smoke-workbench-only]} )); then
  count_dir="$work_dir/project/.woody/extensions/workspace-count"
  mkdir -p "$count_dir"
  cp "$project_dir/SDK/Examples/workspace-count/woody-plugin.json" "$count_dir/"
  (cd "$project_dir/SDK/Examples/workspace-count" && go build -o "$count_dir/plugin" .)
fi
open -n -W -a "$app_bundle" --env "WOODY_DATA_DIR=$work_dir/data" -o "$work_dir/app.log" --stderr "$work_dir/app.log" --args --smoke-workspace "$work_dir/project" --file "$work_dir/project/main.c" --smoke-report "$work_dir/report.json" --smoke-snapshot "$work_dir/editor.png" --smoke-window "$work_dir/window.png" --smoke-debug-window "$work_dir/debug-window.png" "${extra_arguments[@]}"
python3 - "$work_dir/report.json" <<'PY'
import json,sys
result=json.load(open(sys.argv[1]))
print(json.dumps(result,ensure_ascii=False,indent=2))
if not result.get('passed'):sys.exit(1)
PY
print "Artifacts: $work_dir"
