#!/bin/zsh
set -euo pipefail
task_root="${0:A:h:h}"
task_binary="${TMPDIR:-/tmp}/woody-interactive-terminal-smoke"
cd "$task_root"
Runtimes/PTYHost/build.sh
swiftc -parse-as-library -swift-version 5 -o "$task_binary" Sources/WoodyCore/Tasks/TaskModels.swift Sources/WoodyCore/Tasks/TaskProcess.swift Fixtures/InteractiveTerminalSmoke.swift
"$task_binary"
