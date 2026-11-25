import {EditorState, Extension, RangeSet, StateEffect, StateField} from "@codemirror/state";
import {EditorView, GutterMarker, ViewPlugin, gutter, keymap, lineNumbers} from "@codemirror/view";
import {selectAll} from "@codemirror/commands";

type Theme = {appearance?: string; editor?: Record<string, string>; ui?: Record<string, string>; syntax?: Record<string, string>};
type HoverOptions = {theme?: Theme; openLink?: (url: string) => void};
export type BreakpointInput = number | {line: number; verified?: boolean; pending?: boolean; message?: string};
type BreakpointRecord = {line: number; verified?: boolean; pending?: boolean; message?: string};
export type EditorInteractionOptions = {
  command: (id: string, args?: unknown) => void | Promise<unknown>;
  clipboard: {read: () => Promise<string>; write: (text: string) => void | Promise<unknown>};
  toggleBreakpoint: (line: number) => void;
  isReadOnly?: () => boolean;
  canLanguageActions?: () => boolean;
  canDebug?: () => boolean;
  getTheme?: () => Theme;
  onError?: (message: string) => void;
};

let installedStyles = false;
let closeOpenMenu: ((restoreFocus?: boolean) => void) | null = null;
let menuOwner: EditorView | null = null;

/** Scoped DOM styles keep the popup independent of CodeMirror's generated theme classes. */
export function installEditorInteractionStyles() {
  if (installedStyles) return;
  installedStyles = true;
  const style = document.createElement("style");
  style.dataset.woodyEditorInteractions = "true";
  style.textContent = `
.cm-tooltip:has(.woody-hover){border:1px solid var(--woody-hover-border,#414855)!important;border-radius:7px!important;box-shadow:0 8px 28px #0005!important;overflow:hidden}
.cm-tooltip .woody-hover{padding:0;white-space:normal;max-width:min(460px,calc(100vw - 24px));max-height:min(320px,calc(100vh - 32px));overflow:auto;background:var(--ei-background,#282c34);color:var(--ei-foreground,#abb2bf);font:12px/1.5 -apple-system,BlinkMacSystemFont,system-ui,sans-serif;user-select:text;overscroll-behavior:contain}
.woody-hover-section{padding:10px 12px}.woody-hover-section+.woody-hover-section{border-top:1px solid var(--ei-border,#3a414d)}
.woody-hover p{margin:0 0 7px}.woody-hover p:last-child{margin-bottom:0}.woody-hover .woody-hover-plain{white-space:pre-wrap;overflow-wrap:anywhere}
.woody-hover h4,.woody-hover h5,.woody-hover h6{margin:0 0 7px;font-size:12px;line-height:1.4;font-weight:600;color:var(--ei-foreground,#abb2bf)}
.woody-hover h5,.woody-hover h6{font-size:11px;color:var(--ei-muted,#9da5b4)}
.woody-hover h4 code,.woody-hover h5 code,.woody-hover h6 code{background:none;padding:0;color:var(--ei-function,#61afef);font-weight:600}
.woody-hover ul,.woody-hover ol{margin:4px 0 8px;padding-left:18px}.woody-hover li{margin:2px 0}.woody-hover li:last-child{margin-bottom:0}
.woody-hover hr{border:0;border-top:1px solid var(--ei-border,#3a414d);margin:9px 0}
.woody-hover blockquote{margin:7px 0;padding-left:9px;border-left:2px solid var(--ei-border,#414855);color:var(--ei-muted,#9da5b4)}
.woody-hover code{font:11.5px/1.5 SFMono-Regular,Menlo,monospace;background:var(--ei-code-background,#21252b);border-radius:3px;padding:1px 4px;overflow-wrap:anywhere}
.woody-hover-code{position:relative;margin:8px 0 0;padding:8px 10px;background:var(--ei-code-background,#21252b);border:1px solid var(--ei-border,#3a414d);border-radius:5px}
.woody-hover-code:first-child{margin-top:0}.woody-hover-code pre{margin:0;overflow-x:auto;white-space:pre;tab-size:4}.woody-hover-code pre code{display:block;padding:0;background:none;font:11.5px/1.6 SFMono-Regular,Menlo,monospace;overflow-wrap:normal}
.woody-hover-language{display:block;margin-bottom:5px;color:var(--ei-muted,#9da5b4);font-size:9px;line-height:1.2;text-transform:uppercase;letter-spacing:.07em}
.woody-hover .ei-keyword{color:var(--ei-keyword,#c678dd)}.woody-hover .ei-type{color:var(--ei-type,#e5c07b)}.woody-hover .ei-function{color:var(--ei-function,#61afef)}.woody-hover .ei-number{color:var(--ei-number,#d19a66)}.woody-hover .ei-string{color:var(--ei-string,#98c379)}.woody-hover .ei-comment{color:var(--ei-comment,#7f848e);font-style:italic}
.woody-hover a{color:var(--ei-function,#61afef);text-decoration:none}.woody-hover a:hover{text-decoration:underline}.woody-hover a:focus-visible{outline:1px solid var(--ei-function,#61afef);outline-offset:2px}
.woody-hover-truncated{margin-top:8px;font-size:10px;color:var(--ei-muted,#9da5b4)}
.woody-editor-menu{position:fixed;z-index:1000;min-width:232px;max-width:296px;max-height:calc(100vh - 12px);overflow:auto;padding:4px;background:var(--ei-background,#252a33);color:var(--ei-foreground,#abb2bf);border:1px solid var(--ei-border,#414855);border-radius:6px;box-shadow:0 10px 32px #0006;font:12px/1.35 -apple-system,BlinkMacSystemFont,system-ui,sans-serif;user-select:none;outline:none}
.woody-editor-menu button{width:100%;height:26px;display:flex;align-items:center;gap:9px;margin:0;padding:0 8px;border:0;border-radius:3px;background:transparent;color:inherit;font:inherit;text-align:left;white-space:nowrap;cursor:default}
.woody-editor-menu button:not(:disabled):hover,.woody-editor-menu button:not(:disabled):focus-visible{background:var(--ei-selection,#3b4557);color:var(--ei-foreground,#e3e7ef);outline:none}
.woody-editor-menu button:disabled{opacity:.4}.woody-editor-menu .ei-menu-label{flex:1}.woody-editor-menu kbd{font:10px/1.2 -apple-system,BlinkMacSystemFont,system-ui,sans-serif;color:var(--ei-muted,#9da5b4);padding-left:14px}
.woody-editor-menu .ei-menu-rule{height:1px;margin:4px 3px;background:var(--ei-border,#3a414d)}
.woody-editor-menu .ei-menu-error{max-width:270px;padding:5px 8px;color:var(--ei-error,#e06c75);font-size:11px;white-space:normal}
.cm-gutter.cm-breakpoints{width:18px;min-width:18px;max-width:18px;cursor:pointer}
.cm-breakpoints .cm-gutterElement{display:flex!important;align-items:flex-start;justify-content:center;min-width:18px;padding:0!important;cursor:pointer}
.cm-breakpoint-hit{display:flex;align-items:center;justify-content:center;width:18px;height:1lh;min-height:16px;pointer-events:none}
.cm-breakpoint-dot{display:block;width:10px;height:10px;border:1.5px solid #e06c75;border-radius:50%;background:#e06c75;box-sizing:border-box}
.cm-breakpoint-hit[data-state="stored"] .cm-breakpoint-dot{opacity:.85}.cm-breakpoint-hit[data-state="pending"] .cm-breakpoint-dot{background:transparent;border-style:dashed}
.cm-breakpoint-hit[data-state="ghost"] .cm-breakpoint-dot{opacity:0;background:transparent;border-color:#7f848e}
.cm-breakpoints .cm-gutterElement:hover .cm-breakpoint-hit[data-state="ghost"] .cm-breakpoint-dot{opacity:.75}
.cm-lineNumbers .cm-gutterElement{cursor:pointer}.cm-lineNumbers .cm-gutterElement:hover{color:var(--ei-foreground,#d7dae0);background:var(--ei-selection,#363e4c)}
`;
  document.head.appendChild(style);
}

function applyTheme(element: HTMLElement, theme?: Theme) {
  const e = theme?.editor || {}, ui = theme?.ui || {}, syntax = theme?.syntax || {};
  const light = theme?.appearance === "light";
  const values: Record<string, string> = {
    background: e.background || (light ? "#ffffff" : "#282c34"),
    foreground: e.foreground || (light ? "#282c34" : "#abb2bf"),
    muted: ui["text.secondary"] || (light ? "#667080" : "#9da5b4"),
    border: ui["border.subtle"] || (light ? "#d7dce3" : "#3a414d"),
    "code-background": ui["window.background"] || (light ? "#f2f4f7" : "#21252b"),
    selection: light ? "#e8edf5" : "#3b4557",
    keyword: syntax.keyword || "#c678dd", type: syntax.type || "#e5c07b",
    function: syntax.function || "#61afef", number: syntax.number || "#d19a66",
    string: syntax.string || "#98c379", comment: syntax.comment || "#7f848e", error: ui["status.error"] || "#e06c75",
  };
  for (const [key, value] of Object.entries(values)) element.style.setProperty(`--ei-${key}`, value);
}

function decodeEntities(value: string) {
  return value.replace(/&(amp|lt|gt|quot|apos|#39|#\d+|#x[\da-f]+);/gi, (source, name) => {
    const common: Record<string, string> = {amp: "&", lt: "<", gt: ">", quot: '"', apos: "'", "#39": "'"};
    if (common[name.toLowerCase()]) return common[name.toLowerCase()];
    const number = name[1]?.toLowerCase() === "x" ? parseInt(name.slice(2), 16) : parseInt(name.slice(1), 10);
    return number > 0 && number <= 0x10ffff ? String.fromCodePoint(number) : source;
  });
}

function safeLink(value: string): string | null {
  if (/^(https?:|mailto:)/i.test(value)) return value;
  if (/^(\.\.?\/|\/)/.test(value) && !value.startsWith("//")) return value;
  return null;
}

/** A deliberately small Markdown renderer: only constructed elements and text nodes. */
function appendInline(parent: HTMLElement, source: string, options: HoverOptions, depth = 0) {
  if (depth > 4) { parent.append(document.createTextNode(decodeEntities(source))); return; }
  let text = "";
  const flush = () => { if (text) { parent.append(document.createTextNode(decodeEntities(text))); text = ""; } };
  for (let index = 0; index < source.length;) {
    const rest = source.slice(index);
    if (rest[0] === "\\" && rest.length > 1 && /[\\`*_{}\[\]()#+.!<>~-]/.test(rest[1])) { text += rest[1]; index += 2; continue; }
    const code = /^(`+)([\s\S]*?)\1(?!`)/.exec(rest);
    if (code) { flush(); const node = document.createElement("code"); node.textContent = code[2].replace(/\n/g, " "); parent.append(node); index += code[0].length; continue; }
    const link = /^\[([^\]\n]+)\]\(([^\s)]+)(?:\s+"([^"]*)")?\)/.exec(rest);
    if (link) {
      flush(); const url = safeLink(link[2]);
      if (url) {
        const node = document.createElement("a"); node.href = url; node.rel = "noopener noreferrer"; node.target = "_blank";
        if (link[3]) node.title = link[3];
        appendInline(node, link[1], options, depth + 1);
        if (options.openLink) node.addEventListener("click", event => { event.preventDefault(); options.openLink!(url); });
        parent.append(node);
      } else appendInline(parent, link[1], options, depth + 1);
      index += link[0].length; continue;
    }
    const autoLink = /^<(https?:\/\/[^>\s]+)>/.exec(rest);
    if (autoLink) {
      flush(); const node = document.createElement("a"); node.href = autoLink[1]; node.rel = "noopener noreferrer"; node.target = "_blank"; node.textContent = autoLink[1];
      if (options.openLink) node.addEventListener("click", event => { event.preventDefault(); options.openLink!(autoLink[1]); });
      parent.append(node); index += autoLink[0].length; continue;
    }
    const strong = /^(\*\*|__)(?=\S)([\s\S]*?\S)\1/.exec(rest);
    if (strong) { flush(); const node = document.createElement("strong"); appendInline(node, strong[2], options, depth + 1); parent.append(node); index += strong[0].length; continue; }
    const emphasis = /^(\*|_)(?=\S)([^\n]*?\S)\1/.exec(rest);
    if (emphasis && (index === 0 || !/[\w]/.test(source[index - 1]))) { flush(); const node = document.createElement("em"); appendInline(node, emphasis[2], options, depth + 1); parent.append(node); index += emphasis[0].length; continue; }
    const strike = /^~~(?=\S)([^\n]*?\S)~~/.exec(rest);
    if (strike) { flush(); const node = document.createElement("s"); appendInline(node, strike[1], options, depth + 1); parent.append(node); index += strike[0].length; continue; }
    text += source[index++];
  }
  flush();
}

const codeTokens = /\/\*[\s\S]*?\*\/|\/\/[^\n]*|#[^\n]*|"(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*'|\b(?:static|const|let|var|func|function|return|class|struct|enum|interface|public|private|protected|async|await|def|import|from|if|else|for|while|new|throw|throws|try|catch|switch|case|break|continue|typedef|using|namespace|template|virtual|override|final|void|int|float|double|char|bool|boolean|string|number|String|Int|UInt|Double|Float|Bool|size_t|true|false|null|nullptr|nil|None|Self|self)\b|\b\d+(?:\.\d+)?\b|\b[A-Za-z_$][\w$]*(?=\s*\()/g;

function appendCode(parent: HTMLElement, code: string, language: string) {
  const box = document.createElement("div"); box.className = "woody-hover-code";
  if (language) { const label = document.createElement("span"); label.className = "woody-hover-language"; label.textContent = language; box.append(label); }
  const pre = document.createElement("pre"), content = document.createElement("code");
  pre.append(content); box.append(pre); parent.append(box);
  // Signature highlighting is intentionally bounded; large documentation stays plain.
  if (code.length > 8192 || !/^(c|cc|cpp|c\+\+|objc|swift|go|python|py|javascript|js|typescript|ts|tsx|jsx|java|rust|rs|sh|bash|zsh)?$/i.test(language)) { content.textContent = code; return; }
  let last = 0;
  codeTokens.lastIndex = 0;
  for (const match of code.matchAll(codeTokens)) {
    const from = match.index!;
    if (from > last) content.append(document.createTextNode(code.slice(last, from)));
    const value = match[0], token = document.createElement("span");
    token.className = /^\/\/|^\/\*|^#/.test(value) ? "ei-comment" : /^["']/.test(value) ? "ei-string" : /^\d/.test(value) ? "ei-number" : /^(void|int|float|double|char|bool|boolean|string|number|String|Int|UInt|Double|Float|Bool|size_t|Self)$/.test(value) ? "ei-type" : /^\w+$/.test(value) && /^\s*\(/.test(code.slice(from + value.length)) && !/^(if|for|while|switch|catch)$/.test(value) ? "ei-function" : "ei-keyword";
    token.textContent = value; content.append(token); last = from + value.length;
  }
  if (last < code.length) content.append(document.createTextNode(code.slice(last)));
}

function appendMarkdown(parent: HTMLElement, value: string, options: HoverOptions) {
  const lines = value.replace(/\r\n?/g, "\n").split("\n");
  const isBlock = (line: string) => !line.trim() || /^\s{0,3}(?:#{1,6}\s|`{3,}|~{3,}|(?:[-*+] |\d+[.)] )|>)/.test(line) || /^\s{0,3}(?:-{3,}|\*{3,}|_{3,})\s*$/.test(line);
  for (let index = 0; index < lines.length;) {
    const line = lines[index];
    if (!line.trim()) { index++; continue; }
    const fence = /^\s{0,3}(`{3,}|~{3,})\s*([^\s`]*)[^\n]*$/.exec(line);
    if (fence) {
      const marker = fence[1][0], size = fence[1].length, code: string[] = [];
      index++;
      while (index < lines.length && !(new RegExp(`^\\s{0,3}${marker}{${size},}\\s*$`)).test(lines[index])) code.push(lines[index++]);
      if (index < lines.length) index++;
      appendCode(parent, code.join("\n"), fence[2]); continue;
    }
    const heading = /^\s{0,3}(#{1,6})\s+(.+?)\s*#*\s*$/.exec(line);
    if (heading) { const node = document.createElement(heading[1].length <= 3 ? "h4" : heading[1].length <= 5 ? "h5" : "h6"); appendInline(node, heading[2], options); parent.append(node); index++; continue; }
    if (/^\s{0,3}(?:(?:-\s*){3,}|(?:\*\s*){3,}|(?:_\s*){3,})$/.test(line)) { parent.append(document.createElement("hr")); index++; continue; }
    const item = /^\s{0,3}([-*+]|\d+[.)])\s+(.+)$/.exec(line);
    if (item) {
      const ordered = /^\d/.test(item[1]), list = document.createElement(ordered ? "ol" : "ul");
      while (index < lines.length) {
        const next = /^\s{0,3}([-*+]|\d+[.)])\s+(.+)$/.exec(lines[index]);
        if (!next || /^\d/.test(next[1]) !== ordered) break;
        const node = document.createElement("li"); appendInline(node, next[2], options); list.append(node); index++;
      }
      parent.append(list); continue;
    }
    if (/^\s{0,3}>/.test(line)) {
      const node = document.createElement("blockquote"), text: string[] = [];
      while (index < lines.length && /^\s{0,3}>/.test(lines[index])) text.push(lines[index++].replace(/^\s{0,3}>\s?/, ""));
      appendInline(node, text.join("\n"), options); parent.append(node); continue;
    }
    const paragraph = [line]; index++;
    while (index < lines.length && !isBlock(lines[index])) paragraph.push(lines[index++]);
    const node = document.createElement("p"); appendInline(node, paragraph.join(" "), options); parent.append(node);
  }
}

/** Handles LSP MarkupContent, MarkedString and arrays without injecting server HTML. */
export function renderHoverContents(contents: unknown, options: HoverOptions = {}): HTMLElement {
  installEditorInteractionStyles();
  const root = document.createElement("div"); root.className = "woody-hover"; root.dataset.renderer = "markdown-dom"; applyTheme(root, options.theme);
  const values = Array.isArray(contents) ? contents : [contents];
  let remaining = 64 * 1024, truncated = false;
  for (const value of values) {
    let text = typeof value === "string" ? value : value && typeof value === "object" && "value" in value ? String(value.value ?? "") : "";
    if (!text.trim()) continue;
    if (text.length > remaining) { text = text.slice(0, remaining); truncated = true; }
    remaining -= text.length;
    const section = document.createElement("section"); section.className = "woody-hover-section";
    if (value && typeof value === "object" && "language" in value) appendCode(section, text, String(value.language || ""));
    else if (value && typeof value === "object" && "kind" in value && value.kind === "plaintext") { const node = document.createElement("p"); node.className = "woody-hover-plain"; node.textContent = text; section.append(node); }
    else appendMarkdown(section, text, options);
    root.append(section);
    if (remaining <= 0) { truncated = true; break; }
  }
  if (truncated) { const note = document.createElement("p"); note.className = "woody-hover-truncated"; note.textContent = "Documentation truncated"; root.append(note); }
  return root;
}

class BreakpointMarker extends GutterMarker {
  readonly elementClass = "woody-breakpoint-marker";
  constructor(readonly record: BreakpointRecord) { super(); }
  eq(other: GutterMarker) { return other instanceof BreakpointMarker && other.record.line === this.record.line && other.record.verified === this.record.verified && other.record.pending === this.record.pending && other.record.message === this.record.message; }
  toDOM() { return markerDOM(this.record.line, this.record.pending || this.record.verified === false ? "pending" : this.record.verified ? "verified" : "stored", this.record.message); }
}
class EmptyBreakpointMarker extends GutterMarker {
  constructor(readonly line: number) { super(); }
  eq(other: GutterMarker) { return other instanceof EmptyBreakpointMarker && other.line === this.line; }
  toDOM() { return markerDOM(this.line, "ghost"); }
}
function markerDOM(line: number, state: string, message?: string) {
  const node = document.createElement("span"); node.className = "cm-breakpoint-hit"; node.dataset.state = state; node.dataset.breakpointLine = String(line);
  const label = state === "ghost" ? `Add breakpoint at line ${line}` : state === "pending" ? `Unverified breakpoint at line ${line}` : `Remove breakpoint at line ${line}`;
  node.title = message ? `${label}\n${message}` : label;
  node.setAttribute("aria-label", label); node.setAttribute("role", "button");
  if (line === 0) node.setAttribute("aria-hidden", "true");
  const dot = document.createElement("span"); dot.className = "cm-breakpoint-dot"; node.append(dot); return node;
}

export const breakpointEffect = StateEffect.define<readonly BreakpointInput[]>();
export const breakpointState = StateField.define<RangeSet<GutterMarker>>({
  create: () => RangeSet.empty,
  update(value, transaction) {
    value = value.map(transaction.changes);
    if (transaction.docChanged) {
      const mapped = [];
      for (let cursor = value.iter(); cursor.value; cursor.next()) if (cursor.value instanceof BreakpointMarker) {
        const line = transaction.state.doc.lineAt(cursor.from);
        mapped.push(new BreakpointMarker({...cursor.value.record, line: line.number}).range(line.from));
      }
      value = RangeSet.of(mapped, true);
    }
    for (const effect of transaction.effects) if (effect.is(breakpointEffect)) {
      const records = new Map<number, BreakpointRecord>();
      for (const input of effect.value) {
        const record = typeof input === "number" ? {line: input} : input;
        if (!Number.isFinite(record.line)) continue;
        const line = Math.max(1, Math.min(Math.trunc(record.line), transaction.state.doc.lines));
        records.set(line, {...record, line});
      }
      value = RangeSet.of([...records.values()].sort((a, b) => a.line - b.line).map(record => new BreakpointMarker(record).range(transaction.state.doc.line(record.line).from)), true);
    }
    return value;
  },
});

export function breakpointRecords(source: EditorView | EditorState): BreakpointRecord[] {
  const state = source instanceof EditorView ? source.state : source;
  const markers = state.field(breakpointState, false), result: BreakpointRecord[] = [];
  if (markers) for (let cursor = markers.iter(); cursor.value; cursor.next()) if (cursor.value instanceof BreakpointMarker) result.push({...cursor.value.record, line: state.doc.lineAt(cursor.from).number});
  return result;
}

/** Put this before line numbers. Every visible line gets a full-width clickable hit area. */
export function breakpointGutter(toggle: (line: number) => void, canDebug: () => boolean = () => true): Extension {
  installEditorInteractionStyles();
  const click = (view: EditorView, line: {from: number}, event: Event) => {
    const mouse = event as MouseEvent;
    if (mouse.button !== 0 || mouse.ctrlKey || !canDebug()) return false;
    toggle(view.state.doc.lineAt(Math.min(line.from, view.state.doc.length)).number); view.focus(); return true;
  };
  return [breakpointState, gutter({
    class: "cm-breakpoints", renderEmptyElements: true,
    markers: view => view.state.field(breakpointState),
    initialSpacer: () => new EmptyBreakpointMarker(0),
    lineMarker: (view, line, markers) => markers.some(marker => marker instanceof BreakpointMarker) ? null : new EmptyBreakpointMarker(view.state.doc.lineAt(line.from).number),
    lineMarkerChange: update => update.docChanged,
    domEventHandlers: {mousedown: click},
  }), keymap.of([{key: "F9", run: view => { if (!canDebug()) return false; toggle(view.state.doc.lineAt(view.state.selection.main.head).number); return true; }}])];
}

/** Users can also click a number, rather than discovering a small empty gutter. */
export function clickableLineNumbers(toggle: (line: number) => void, canDebug: () => boolean = () => true): Extension {
  return lineNumbers({domEventHandlers: {mousedown: (view, line, event) => {
    const mouse = event as MouseEvent;
    if (mouse.button !== 0 || mouse.ctrlKey || !canDebug()) return false;
    toggle(view.state.doc.lineAt(line.from).number); view.focus(); return true;
  }}});
}

function selectedRange(view: EditorView) {
  const range = view.state.selection.main;
  if (!range.empty) return {from: range.from, to: range.to, text: view.state.sliceDoc(range.from, range.to)};
  const line = view.state.doc.lineAt(range.head), from = line.from;
  const to = line.to < view.state.doc.length ? line.to + 1 : line.to;
  return {from, to, text: view.state.sliceDoc(from, to)};
}

type MenuItem = {label: string; key?: string; disabled?: boolean; run: () => void | Promise<unknown>} | null;

function openContextMenu(view: EditorView, x: number, y: number, line: number, options: EditorInteractionOptions) {
  closeOpenMenu?.(false);
  installEditorInteractionStyles();
  const menu = document.createElement("div"); menu.className = "woody-editor-menu"; menu.setAttribute("role", "menu"); menu.setAttribute("aria-label", "Editor actions"); menu.tabIndex = -1; applyTheme(menu, options.getTheme?.());
  const readOnly = options.isReadOnly?.() || view.state.readOnly, composing = view.composing;
  const languageActions = options.canLanguageActions?.() !== false;
  const selected = selectedRange(view), before = view.state.doc;
  const current = () => view.dom.isConnected && view.state.doc === before;
  const copy = async () => { await options.clipboard.write(selected.text); };
  const cut = async () => { await copy(); if (current()) view.dispatch({changes: {from: selected.from, to: selected.to, insert: ""}, selection: {anchor: selected.from}, userEvent: "delete.cut"}); };
  const paste = async () => { const text = await options.clipboard.read(); if (!current()) return; const selection = view.state.selection.main; view.dispatch({changes: {from: selection.from, to: selection.to, insert: text}, selection: {anchor: selection.from + text.length}, userEvent: "input.paste"}); };
  const command = (id: string) => () => options.command(id);
  const hasBreakpoint = breakpointRecords(view).some(record => record.line === line);
  const items: MenuItem[] = [
    {label: "Go to Definition", key: "F12", disabled: !languageActions, run: command("woody.editor.definition")},
    {label: "Find References", key: "⇧F12", disabled: !languageActions, run: command("woody.editor.references")},
    {label: "Rename Symbol…", key: "F2", disabled: readOnly || composing || !languageActions, run: command("woody.editor.rename")},
    null,
    {label: "Cut", key: "⌘X", disabled: readOnly || composing || !selected.text, run: cut},
    {label: "Copy", key: "⌘C", disabled: !selected.text, run: copy},
    {label: "Paste", key: "⌘V", disabled: readOnly || composing, run: paste},
    {label: "Select All", key: "⌘A", run: () => { selectAll(view); }},
    null,
    {label: "Format Document", key: "⇧⌥F", disabled: readOnly || composing || !languageActions, run: command("woody.editor.format")},
    {label: "Toggle Line Comment", key: "⌘/", disabled: readOnly || composing, run: command("woody.editor.comment")},
    {label: hasBreakpoint ? "Remove Breakpoint" : "Add Breakpoint", key: "F9", disabled: options.canDebug?.() === false, run: () => options.toggleBreakpoint(line)},
  ];
  const close = (restoreFocus = true) => {
    menu.remove(); document.removeEventListener("pointerdown", outside, true); document.removeEventListener("scroll", scroll, true); window.removeEventListener("resize", resized);
    if (closeOpenMenu === close) { closeOpenMenu = null; menuOwner = null; }
    if (restoreFocus && view.dom.isConnected) view.focus();
  };
  const outside = (event: Event) => { if (!menu.contains(event.target as Node)) close(false); };
  const scroll = (event: Event) => { if (!menu.contains(event.target as Node)) close(false); };
  const resized = () => close(false);
  closeOpenMenu = close;
  menuOwner = view;
  const activate = async (item: Exclude<MenuItem, null>) => {
    if (item.disabled) return;
    close();
    try { await item.run(); } catch (error) { options.onError?.(String((error as Error)?.message || error)); }
  };
  for (const item of items) {
    if (!item) { const rule = document.createElement("div"); rule.className = "ei-menu-rule"; rule.setAttribute("role", "separator"); menu.append(rule); continue; }
    const button = document.createElement("button"); button.type = "button"; button.setAttribute("role", "menuitem"); button.disabled = !!item.disabled;
    const label = document.createElement("span"); label.className = "ei-menu-label"; label.textContent = item.label; button.append(label);
    if (item.key) { const key = document.createElement("kbd"); key.textContent = item.key; button.append(key); }
    button.addEventListener("click", () => { void activate(item); }); menu.append(button);
    button.addEventListener("pointerenter", () => { if (!button.disabled) button.focus({preventScroll: true}); });
  }
  // Keep the editor selection stable while pointer actions select a menu entry.
  menu.addEventListener("mousedown", event => event.preventDefault());
  menu.addEventListener("contextmenu", event => event.preventDefault());
  menu.addEventListener("keydown", event => {
    const buttons = [...menu.querySelectorAll<HTMLButtonElement>("button:not(:disabled)")];
    const active = buttons.indexOf(document.activeElement as HTMLButtonElement);
    if (event.key === "Escape" || event.key === "Tab") { event.preventDefault(); close(); }
    else if (["ArrowDown", "ArrowUp", "Home", "End"].includes(event.key)) {
      event.preventDefault();
      const index = event.key === "Home" ? 0 : event.key === "End" ? buttons.length - 1 : event.key === "ArrowDown" ? (active + 1 + buttons.length) % buttons.length : (active - 1 + buttons.length) % buttons.length;
      buttons[index]?.focus({preventScroll: true});
    }
  });
  document.body.append(menu);
  const rect = menu.getBoundingClientRect();
  menu.style.left = `${Math.max(6, Math.min(x, window.innerWidth - rect.width - 6))}px`;
  menu.style.top = `${Math.max(6, Math.min(y, window.innerHeight - rect.height - 6))}px`;
  document.addEventListener("pointerdown", outside, true); document.addEventListener("scroll", scroll, true); window.addEventListener("resize", resized);
  menu.querySelector<HTMLButtonElement>("button:not(:disabled)")?.focus({preventScroll: true});
}

export function editorContextMenu(options: EditorInteractionOptions): Extension {
  return [ViewPlugin.fromClass(class {constructor(readonly view: EditorView) {} destroy() {if (menuOwner === this.view) closeOpenMenu?.(false);}}), EditorView.domEventHandlers({contextmenu(event, view) {
    event.preventDefault();
    event.stopPropagation();
    if (view.composing) return true;
    const onGutter = (event.target as Element)?.closest?.(".cm-gutters");
    let position: number;
    if (onGutter) position = view.lineBlockAtHeight(event.clientY - view.documentTop).from;
    else position = view.posAtCoords({x: event.clientX, y: event.clientY}, false) ?? view.state.selection.main.head;
    position = Math.max(0, Math.min(position, view.state.doc.length));
    const insideSelection = view.state.selection.ranges.some(range => !range.empty && range.from <= position && position <= range.to);
    if (!insideSelection && !onGutter) view.dispatch({selection: {anchor: position}, userEvent: "select.pointer"});
    view.focus();
    openContextMenu(view, event.clientX, event.clientY, view.state.doc.lineAt(position).number, options); return true;
  }}), keymap.of([{key: "Shift-F12", run: () => {if(options.canLanguageActions?.() === false) return false;void options.command("woody.editor.references");return true;}}, {key: "Shift-F10", run: view => {
    const position = view.state.selection.main.head, rect = view.coordsAtPos(position) || view.dom.getBoundingClientRect();
    openContextMenu(view, rect.left, rect.bottom + 3, view.state.doc.lineAt(position).number, options); return true;
  }}])];
}

export function closeEditorContextMenu() { closeOpenMenu?.(); }

export function editorInteractionStats() {
  return {contextMenuOpen: !!document.querySelector(".woody-editor-menu"), contextMenuItems: document.querySelectorAll(".woody-editor-menu button").length, breakpointGutters: document.querySelectorAll(".cm-gutter.cm-breakpoints").length, formattedHovers: document.querySelectorAll('.woody-hover[data-renderer="markdown-dom"]').length};
}
