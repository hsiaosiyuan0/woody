#!/bin/zsh
set -eu
task_root="${0:A:h:h}"
task_binary="${TMPDIR:-/tmp}/woody-language-debug-smoke"
cd "$task_root"
Runtimes/PTYHost/build.sh
swiftc -parse-as-library -swift-version 5 -o "$task_binary" Sources/WoodyCore/Tasks/*.swift Sources/WoodyCore/Debug/*.swift Sources/WoodyCore/Transport/ContentLengthFramer.swift Sources/WoodyCore/Transport/FramedProcessConnection.swift Fixtures/LanguageDebugSmoke.swift
"$task_binary" "$task_root" "${1:-all}"
