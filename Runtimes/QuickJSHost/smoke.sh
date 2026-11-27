#!/bin/sh
set -eu
RUNTIME_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
REPO_DIR=$(CDPATH= cd -- "$RUNTIME_DIR/../.." && pwd)
mkdir -p "$REPO_DIR/.build/tools"
swiftc -swift-version 5 -parse-as-library \
  "$REPO_DIR/Sources/WoodyCore/Transport/ContentLengthFramer.swift" \
  "$REPO_DIR/Sources/WoodyCore/Transport/FramedProcessConnection.swift" \
  "$REPO_DIR/Sources/WoodyCore/Transport/JSONRPCProcess.swift" \
  "$REPO_DIR/Sources/WoodyCore/Extensions/PluginBarItem.swift" \
  "$REPO_DIR/Sources/WoodyCore/Extensions/PluginManager.swift" \
  "$RUNTIME_DIR/smoke.swift" -o "$REPO_DIR/.build/tools/plugin-smoke"
exec "$REPO_DIR/.build/tools/plugin-smoke" "$REPO_DIR"
