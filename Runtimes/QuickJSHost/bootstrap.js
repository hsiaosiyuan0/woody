(() => {
  const pending = new Map();
  const handlers = new Map();
  const disposers = [];
  const timers = new Map();
  let sequence = 0, timerSequence = 0, handlerSequence = 0;
  let context = {}, pluginModule;
  const send = object => __sendRPC(JSON.stringify(object));
  const call = (method, parameters = {}) => new Promise((resolve, reject) => {
    const id = `p:${context.instanceId}:${++sequence}`;
    pending.set(id, {resolve, reject});
    send({jsonrpc: "2.0", id, method, params: {...parameters, context}});
  });
  const register = async (kind, id, handler, metadata = {}) => {
    if (typeof handler !== "function") throw new TypeError("A handler function is required");
    const handlerId = `handler-${++handlerSequence}`;
    handlers.set(handlerId, handler);
    try {
      const {registrationId} = await call("host/register", {kind, id, handlerId, metadata});
      let disposed = false;
      const registration = {id: registrationId, async dispose() {
        if (disposed) return;
        disposed = true;
        handlers.delete(handlerId);
        await call("host/unregister", {registrationId});
      }};
      disposers.push(registration);
      return registration;
    } catch (error) { handlers.delete(handlerId); throw error; }
  };
  const host = {
    commands: {
      register: (id, handler) => register("command", id, handler),
      execute: (command, args) => call("host/commands/execute", {command, args}),
    },
    documents: {
      read: (uri, range) => call("host/documents/read", {uri, range}),
      applyEdit: edits => call("host/documents/applyEdit", {edits}),
      subscribe: (selector, options, handler) => register("documentSubscription", `subscription-${++handlerSequence}`, handler, {selector, options}),
    },
    tasks: {
      run: spec => call("host/tasks/run", typeof spec === "string" ? {taskId: spec} : spec),
      registerProvider: (id, handler) => register("taskProvider", id, handler),
    },
    build: {registerProvider: (id, handler) => register("buildProvider", id, handler)},
    debug: {registerAdapter: (id, handler) => register("debugAdapter", id, handler)},
    languages: {registerServer: (id, handler) => register("languageServer", id, handler)},
    toolchains: {register: (id, handler) => register("toolchain", id, handler)},
    devices: {registerProvider: (id, handler) => register("deviceProvider", id, handler)},
    workbench: {updateItem: (location, id, changes) => call("host/workbench/updateItem", {location, id, changes})},
    views: {registerDataSource: (id, handler) => register("view", id, handler)},
    settings: {read: (key, defaultValue) => call("host/settings/read", {key, defaultValue})},
    output: {append: (channel, text) => call("host/output/append", {channel, text: String(text)})},
    process: {run: spec => call("host/process/run", spec)},
    workspace: {
      findFiles: (query, cursor) => call("host/workspace/findFiles", {query, cursor}),
      fs: {
        read: path => call("host/workspace/fs/read", {path}),
        write: (path, text) => call("host/workspace/fs/write", {path, text}),
        stat: path => call("host/workspace/fs/stat", {path}),
      },
    },
  };
  globalThis.woody = host;
  globalThis.console = Object.fromEntries(["log", "info", "warn", "error", "debug"].map(level => [level, (...args) => {
    send({jsonrpc: "2.0", method: "host/output/append", params: {channel: level, text: args.map(value => typeof value === "string" ? value : JSON.stringify(value)).join(" ") + "\n", context}});
  }]));
  globalThis.setTimeout = (callback, delay = 0, ...args) => {
    const id = ++timerSequence;
    timers.set(id, {callback, args, at: Date.now() + Math.max(0, Number(delay) || 0)});
    return id;
  };
  globalThis.clearTimeout = id => timers.delete(id);
  globalThis.setInterval = (callback, delay = 0, ...args) => {
    const id = setTimeout(callback, delay, ...args);
    timers.get(id).interval = Math.max(1, Number(delay) || 1);
    return id;
  };
  globalThis.clearInterval = globalThis.clearTimeout;
  globalThis.__woodyNextTimer = () => timers.size ? Math.max(0, Math.min(...[...timers.values()].map(timer => timer.at)) - Date.now()) : -1;
  globalThis.__woodyTick = () => {
    for (const [id, timer] of timers) {
      if (timer.at > Date.now()) continue;
      if (timer.interval) timer.at = Date.now() + timer.interval; else timers.delete(id);
      try { timer.callback(...timer.args); } catch (error) { console.error(error.stack || error.message || error); }
    }
  };
  const respond = (id, result) => { if (id !== undefined) send({jsonrpc: "2.0", id, result: result === undefined ? null : result}); };
  globalThis.__woodyReceive = async message => {
    if (!message.method) {
      const request = pending.get(message.id);
      if (!request) return;
      pending.delete(message.id);
      if (message.error) request.reject(Object.assign(new Error(message.error.message), {code: message.error.code, data: message.error.data}));
      else request.resolve(message.result);
      return;
    }
    let release = false;
    try {
      switch (message.method) {
        case "plugin/activate": {
          context = {instanceId: message.params.instanceId, generation: message.params.generation, workspaceId: message.params.workspaceId, rootPath: message.params.rootPath};
          const entry = message.params.entry.startsWith("/") ? message.params.entry : `${message.params.packagePath}/${message.params.entry}`;
          pluginModule = await import(entry);
          if (typeof pluginModule.activate !== "function") throw new Error("Plugin entry must export activate(context)");
          await pluginModule.activate({...context, packagePath: message.params.packagePath, subscriptions: disposers});
          respond(message.id, {activated: true, runtime: "quickjs"});
          break;
        }
        case "plugin/invoke": {
          const handler = handlers.get(message.params.handlerId);
          if (!handler) throw new Error("Handler was disposed or is missing");
          if (message.params.context?.generation !== context.generation) throw new Error("Stale plugin generation");
          const result = await handler(message.params.arguments, {...context});
          respond(message.id, result);
          break;
        }
        case "plugin/deactivate":
          timers.clear();
          if (pluginModule?.deactivate) await pluginModule.deactivate();
          for (const disposer of [...new Set(disposers)].reverse()) await disposer.dispose?.();
          handlers.clear();
          respond(message.id, null);
          release = true;
          break;
        case "$/cancelRequest":
          // Host operations accept cancellation in their own lifecycle. Never replay a command.
          break;
        default: throw Object.assign(new Error(`Unknown plugin method ${message.method}`), {code: -32601});
      }
    } catch (error) {
      if (message.id !== undefined) send({jsonrpc: "2.0", id: message.id, error: {code: Number(error.code) || -32603, message: String(error.message || error), data: {stack: error.stack || ""}}});
      else console.error(error.stack || error);
      if (message.method === "plugin/activate") release = true;
    }
    if (release) __releaseRuntime();
  };
})();
