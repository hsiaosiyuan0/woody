#!/bin/zsh
set -eu
task_root="${0:A:h:h}"
task_project="${1:?Pass an already built ESP-IDF ESP32 hello_world project directory}"
task_sdk="${2:-$HOME/esp/esp-idf}"
task_binary="${TMPDIR:-/tmp}/woody-embedded-debug-smoke"
task_adapter="${TMPDIR:-/tmp}/woody-gdb-dap"
cd "$task_root/Adapters/GDBMI"
go build -o "$task_adapter" .
cd "$task_root"
swiftc -parse-as-library -swift-version 5 -o "$task_binary" Sources/WoodyCore/Tasks/*.swift Sources/WoodyCore/Debug/*.swift Sources/WoodyCore/Transport/ContentLengthFramer.swift Sources/WoodyCore/Transport/FramedProcessConnection.swift Fixtures/EmbeddedDebugSmoke.swift
"$task_binary" "$task_project" "$task_adapter" "$task_sdk"
