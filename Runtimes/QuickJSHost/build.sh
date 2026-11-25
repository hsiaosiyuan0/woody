#!/bin/sh
set -eu
RUNTIME_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
REPO_DIR=$(CDPATH= cd -- "$RUNTIME_DIR/../.." && pwd)
OUTPUT_PATH=${1:-"$REPO_DIR/.build/tools/woody-quickjs-host"}
mkdir -p "$(dirname -- "$OUTPUT_PATH")" "$REPO_DIR/.build/quickjs"
python3 - "$RUNTIME_DIR" "$REPO_DIR/.build/quickjs/embedded.h" <<'PY'
import pathlib,sys
source,destination=map(pathlib.Path,sys.argv[1:])
with destination.open('w') as out:
    for variable,name in [('woody_bootstrap','bootstrap.js'),('woody_host_module','host-module.mjs')]:
        data=(source/name).read_bytes()
        out.write('static const unsigned char '+variable+'[] = {'+','.join(map(str,data))+',0};\n')
PY
QUICKJS_DIR="$REPO_DIR/Vendor/QuickJS"
QUICKJS_VERSION=$(cat "$QUICKJS_DIR/VERSION")
clang -O2 -mmacosx-version-min=14.0 -DNDEBUG -D_GNU_SOURCE -DCONFIG_VERSION="\"$QUICKJS_VERSION\"" \
  -I"$QUICKJS_DIR" -I"$REPO_DIR/.build/quickjs" \
  "$RUNTIME_DIR/main.c" "$QUICKJS_DIR/quickjs.c" "$QUICKJS_DIR/dtoa.c" \
  "$QUICKJS_DIR/libregexp.c" "$QUICKJS_DIR/libunicode.c" "$QUICKJS_DIR/cutils.c" \
  -lm -lpthread -o "$OUTPUT_PATH"
printf 'Built %s\n' "$OUTPUT_PATH"
