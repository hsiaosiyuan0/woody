#!/bin/zsh
set -eu
task_root="${0:A:h:h}"
task_binary="${TMPDIR:-/tmp}/woody-build-debug-smoke"
cd "$task_root"
Runtimes/PTYHost/build.sh
swiftc -parse-as-library -swift-version 5 -o "$task_binary" Sources/WoodyCore/Tasks/*.swift Sources/WoodyCore/Debug/*.swift Sources/WoodyCore/Transport/ContentLengthFramer.swift Sources/WoodyCore/Transport/FramedProcessConnection.swift Fixtures/BuildDebugSmoke.swift
if [[ "${1:-}" == "--matrix" ]]; then
  "$task_binary" "$task_root/Fixtures/native" main.c
  "$task_binary" "$task_root/Fixtures/cpp" main.cpp
  "$task_binary" "$task_root/Fixtures/swift" Sources/Fixture/main.swift
else
  "$task_binary" "${1:-$task_root/Fixtures/native}" "${2:-main.c}"
fi
