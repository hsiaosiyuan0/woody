# PTY exec host

A small native C executable attaches fd 0 as the child session's controlling
terminal with the public Darwin `TIOCSCTTY` ioctl, sets the foreground process
group and immediately execs the requested program. It adds no persistent
process and no language runtime. `TaskProcess` spawns it with public
`POSIX_SPAWN_SETSID`, reset signal dispositions and an empty signal mask.

This is required for actual interactive shell job control: `isatty` and copied
PTY descriptors alone do not establish a controlling terminal on Darwin.

`build.sh [output]` defaults to `.build/tools/woody-pty-host`. The application
bundles it in `Contents/MacOS`. Standalone clients can set `WOODY_PTY_HOST`.
`Fixtures/run-interactive-terminal-smoke.sh` builds the helper and verifies
UTF-8 stdin/output, resize, foreground Ctrl-C and shell exit with real zsh.
