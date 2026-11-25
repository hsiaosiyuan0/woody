#!/bin/sh
set -eu
EXTENSIONS_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
case "$(uname -m)" in arm64) PLATFORM=darwin-arm64;; *) PLATFORM=darwin-x86_64;; esac
PLUGIN_DIR="$EXTENSIONS_DIR/woody.go-tools"
mkdir -p "$PLUGIN_DIR/bin/$PLATFORM"
cd "$PLUGIN_DIR"
go build -trimpath -ldflags='-s -w' -o "bin/$PLATFORM/plugin" .
printf 'Built Go editing extension for %s\n' "$PLATFORM"
