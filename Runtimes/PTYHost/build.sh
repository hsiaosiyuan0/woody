#!/bin/zsh
set -euo pipefail
task_root="${0:A:h:h:h}"
task_output="${1:-$task_root/.build/tools/woody-pty-host}"
mkdir -p "${task_output:h}"
xcrun clang -O2 -Wall -Wextra -mmacosx-version-min=14.0 "$task_root/Runtimes/PTYHost/main.c" -o "$task_output"
