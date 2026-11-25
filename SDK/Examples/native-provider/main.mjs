import {build, debug, process} from "woody:host";

async function xcodeTool(name) {
  const result = await process.run({executable: "/usr/bin/xcrun", args: ["--find", name]});
  if (result.exitCode !== 0) throw new Error(`Cannot find ${name}: ${result.output}`);
  return result.stdout.trim();
}

export async function activate(context) {
  context.subscriptions.push(await build.registerProvider("example.native.build", async request => {
    const root = request.workspaceRoot;
    const source = request.options.source || "main.c";
    const program = `${root}/.woody/plugin-program`;
    const sdk = await process.run({executable: "/usr/bin/xcrun", args: ["--sdk", "macosx", "--show-sdk-path"]});
    if (sdk.exitCode !== 0) throw new Error(`Cannot find macOS SDK: ${sdk.output}`);
    return {
      processes: [{executable: await xcodeTool("clang++"), args: ["-isysroot", sdk.stdout.trim(), "-x", "c++", "-g", "-O0", `${root}/${source}`, "-o", program], cwd: root}],
      artifacts: [{role: "executable", kind: "executable", path: program}],
      resourceKeys: [`buildDir:${root}/.woody`],
    };
  }));
  context.subscriptions.push(await debug.registerAdapter("example.native.debug", async request => ({
    transport: {kind: "stdio", executable: await xcodeTool("lldb-dap"), args: []},
    configuration: {program: request.program, cwd: request.workspaceRoot, args: request.configuration.args || [], stopOnEntry: false},
  })));
}
