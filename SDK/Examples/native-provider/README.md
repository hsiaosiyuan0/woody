# Native build/debug provider example

Install this folder from Extensions, or copy it into `.woody/extensions`.
It compiles `main.c` as C++ with the selected Xcode compiler, publishes an
executable artifact, and independently resolves the LLDB DAP transport. It uses
real QuickJS Host process calls to locate the tools; no Node or App language
switch is involved. Change the compiler arguments and adapter descriptor to
support another compiled language.

Provider IDs must use the owning extension's namespace (`example.native.*`).

Add a provider task with `kind: "provider"` and
`providerTask: {"providerId":"example.native.build","action":"build"}`.
Use `type: "example.native.debug"` with that task as `preLaunchTask` and
`program: "${artifact:<task-id>:executable}"` in `.woody/launch.json`.
The build request's `options.source` can choose a different source filename.

`scripts/run-app-smoke.sh` loads a temporary copy and verifies its real build
artifact, breakpoint, evaluation, step, and normal target exit inside the App.
