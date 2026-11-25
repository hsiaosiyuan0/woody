import {commands, documents, settings, output} from "woody:host";

export async function activate(context) {
  context.subscriptions.push(await commands.register("woody.quickjs-tools.insertHeader", async () => {
    const document = await documents.read(undefined, {from: 0, to: 0});
    const header = await settings.read("woody.quickjs-tools.header", "Created with Woody");
    const text = `// ${typeof header === "object" ? header.value : header}\n`;
    return documents.applyEdit([{uri: document.uri, version: document.version, changes: [{from: 0, to: 0, insert: text}]}]);
  }));
  context.subscriptions.push(await commands.register("woody.quickjs-tools.uppercase", async () => {
    const document = await documents.read(undefined, {from: 0, to: 0});
    const {from = 0, to = 0} = document.selection || {};
    if (from === to) return {applied: false, reason: "Select text to uppercase"};
    if (to - from > 512 * 1024) throw new Error("Select less than 512K characters for this command");
    const selected = await documents.read(document.uri, {from, to});
    if (selected.version !== document.version) return {applied: false, reason: "The document changed; try the command again"};
    return documents.applyEdit([{uri: document.uri, version: document.version, changes: [{from, to, insert: selected.text.toUpperCase()}]}]);
  }));
  await output.append("QuickJS", "Editing tools activated in QuickJS (no Node runtime).\n");
}
