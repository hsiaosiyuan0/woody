/// <reference path="./workbench-css.d.ts" />
import "./workbench.css";
import {solarIcon, hydrateSolarIcons, tabCloseIcon} from "./icons";
import {fileIcon, folderIcon} from "./file-icons";
import {installTabReordering} from "./tab-reorder";
import {installBarItems} from "./bar-items";
export {solarIcon as workbenchIcon} from "./icons";

type AnyRecord = Record<string, any>;
type MenuItem = {label?: string; icon?: string; shortcut?: string; detail?: string; action?: () => void; disabled?: boolean; separator?: boolean; selected?: boolean; key?: string; tooltip?: string; readout?: boolean};
export type DocumentViewAction = {label: string; shortcut: string; action: () => void};
type WorkbenchOptions = {
  emit: (action: string, payload?: any) => void;
  editorLayout: () => {split: boolean; previewDocument?: string};
};
let state: AnyRecord = {};
let emit: WorkbenchOptions["emit"] = () => {};
let editorLayout: WorkbenchOptions["editorLayout"];
let initialized = false, menuAnchor: HTMLElement | null = null, restoreFocus: HTMLElement | null = null;
let tabReordering: ReturnType<typeof installTabReordering> | undefined;
let barItems: ReturnType<typeof installBarItems>;
let searchDraft = "", extensionQuery = "", paletteQuery = "", paletteIndex = 0, keybindingsScope = "user";
let lastFocus = "", sidebarWidth = 208, panelHeight = 180;
const rendered = new Map<string, string>(), expandedDirectories = new Map<string, boolean>(), expandedVariables = new Set<number>();
const outputs = new Map<string, string>(), outputRevisions = new Map<string, number>();
let outputPaint: ReturnType<typeof setTimeout> | null = null, paintedOutput = {channel: "", revision: -1, text: ""};
const $ = (id: string) => document.getElementById(id)!;
const esc = (value: any) => String(value ?? "").replace(/[&<>"']/g, x => ({"&":"&amp;","<":"&lt;",">":"&gt;",'"':"&quot;","'":"&#39;"}[x]!));
const basename = (path: string) => String(path || "").split("/").filter(Boolean).pop() || "";
const fmt = (value: any) => typeof value === "string" ? value : JSON.stringify(value ?? "");
const icon = solarIcon;
function button(label: string, name: string, action: string, extra = "") { return `<button type="button" class="wb-icon-button" data-action="${esc(action)}" title="${esc(label)}" aria-label="${esc(label)}" ${extra}>${icon(name)}</button>`; }
// Native dictionaries can arrive with different key orders on each snapshot.
// Equal state must retain its DOM, including targets between mouse down and up.
function renderSignature(data: any): string {return JSON.stringify(data,(_key,value)=>value&&typeof value==="object"&&!Array.isArray(value)?Object.fromEntries(Object.keys(value).sort().map(key=>[key,value[key]])):value);}
function changed(key: string, data: any) { const value=renderSignature(data);if(rendered.get(key)===value)return false;rendered.set(key,value);return true; }
function currentSidebar() {return typeof state.sidebar === "object" ? state.sidebar.id || "files" : state.sidebar || "files";}
function sidebarVisible() {return state.sidebarVisible ?? state.sidebar?.visible ?? true;}
function currentTab() {return state.panel?.tab || "Build";}
function activeDocument() {return (state.documents || []).find((d:any) => d.id === state.activeID || d.active);}
function setPanel(tab: string, visible = true) { state.panel={...state.panel,tab,visible};emit("setPanel",{tab,visible});renderPanel();notifyLayout(); }
function notifyLayout() {window.dispatchEvent(new Event("resize"));window.dispatchEvent(new CustomEvent("woody:panel-changed",{detail:{tab:currentTab(),visible:!!state.panel?.visible}}));}
function command(id: string, args?: any) { closeMenu(false);emit("command",{id,args}); }
function changeSidebar(id: string) {const visible=currentSidebar()===id ? !sidebarVisible():true;state.sidebar=id;state.sidebarVisible=visible;emit("setSidebar",{id,visible});renderSidebar();notifyLayout();}
function focusEditor() {emit("focusEditor",{});}
function setFocus(context: string) {if(context!==lastFocus){lastFocus=context;emit("webFocus",{context});}}
function focusContext(target: HTMLElement) {
  if (target.closest(".wb-bar-slot") || (target.closest("#wb-menu") && menuAnchor?.closest(".wb-bar-slot"))) return "bar";
  if (target.closest("#terminal-host,#serial-terminal-host")) return "terminal";
  if (target.closest("input,textarea,.cm-search,.wb-output") || (target.closest("[contenteditable=true]") && !target.closest(".cm-content"))) return "input";
  return target.closest(".cm-editor,.cm-content") ? "editor" : "chrome";
}

export function initWorkbench(options: WorkbenchOptions) {
  emit=options.emit;editorLayout=options.editorLayout;if(initialized)return;initialized=true;
  hydrateSolarIcons(document);
  barItems = installBarItems(({pluginID, id, location}) => emit("runBarItem", {pluginID, id, location}));
  tabReordering = installTabReordering($("wb-document-tabs"), (id, before) => emit("reorderDocument", {id, before}));
  document.addEventListener("click",handleClick);
  document.addEventListener("contextmenu",handleContextMenu);
  document.addEventListener("keydown",handleKeyDown,true);
  document.addEventListener("pointerdown",event=>{if(!$("wb-menu").contains(event.target as Node) && !(event.target as Element).closest("[data-menu]"))closeMenu(false);const target=event.target as HTMLElement;setFocus(focusContext(target));},true);
  document.addEventListener("focusin",event=>{const target=event.target as HTMLElement;setFocus(focusContext(target));});
  $("wb-search-input").addEventListener("input",event=>{searchDraft=(event.target as HTMLInputElement).value;});
  $("wb-search-form").addEventListener("submit",event=>{event.preventDefault();emit("search",{query:searchDraft});});
  $("wb-evaluate-form").addEventListener("submit",event=>{event.preventDefault();const input=$("wb-evaluate-input") as HTMLInputElement;const expression=input.value.trim();if(expression){emit("evaluate",{expression});input.value="";}});
  $("wb-palette-input").addEventListener("input",event=>{paletteQuery=(event.target as HTMLInputElement).value;paletteIndex=0;renderPaletteResults();});
  $("wb-settings-content").addEventListener("change",handleSettingChange);
  $("wb-settings-content").addEventListener("input", event => {
    const input = event.target;
    if (input instanceof HTMLInputElement && input.id === "wb-extension-search") {
      extensionQuery = input.value;
      renderExtensions();
    }
  });
  $("wb-settings-content").addEventListener("focusout",()=>setTimeout(()=>renderModal(),0));
  installResize($("wb-sidebar-resizer"),"sidebar");installResize($("wb-panel-resizer"),"panel");installWindowDrag();
  window.addEventListener("resize",()=>{if(!$("wb-menu").hidden)closeMenu(false);});
  updateWorkbench({});
}

export function updateWorkbench(next: AnyRecord) {
  const previous=state;state={...state,...next};
  if (previous.activeID !== state.activeID && menuAnchor?.id === "wb-status-details") closeMenu(false);
  if(next.panel)state.panel={...(previous.panel || {}),...next.panel};
  if(next.settings)state.settings={...(previous.settings || {}),...next.settings};
  if(next.panel?.outputs)for(const [channel,text] of Object.entries(next.panel.outputs))receiveWorkbenchOutput({channel,text:String(text??"")});
  applyTheme();renderToolbar();renderTabs();renderWelcome();renderBreadcrumbs();renderSidebar();renderPanel();renderStatus();renderPalette();renderModal();renderError();
  if (changed("bar-items", state.barItems || [])) {
    barItems.update(state.barItems || []);
    if (menuAnchor?.dataset.menu === "bar-more") {
      const anchor = menuAnchor;
      if (anchor.hidden || anchor.closest("[hidden]")) {
        closeMenu(false);
        const slot = anchor.closest(".wb-bar-slot")!;
        const fallback = slot.querySelector<HTMLButtonElement>("button.wb-bar-item:not(:disabled):not(.is-overflow)");
        (fallback || $(slot.closest("#wb-toolbar") ? "wb-project-button" : "wb-status-details")).focus();
      } else {
        const key = (document.activeElement as HTMLElement)?.dataset.itemKey;
        showMenu(anchor, barItems.overflow(anchor), {focusKey:key});
      }
    }
  }
  prepareMenuTriggers();
}
function applyTheme() {
  const theme=state.theme?.raw || state.theme || {},ui=theme.ui || {},editor=theme.editor || {};
  if(!changed("theme",theme))return;
  const values:Record<string,string>={"--wb-bg":ui["window.background"]||"#21252b","--wb-editor":editor.background||"#282c34","--wb-text":ui["text.primary"]||editor.foreground||"#abb2bf","--wb-muted":ui["text.secondary"]||"#8b929f","--wb-border":ui["border.subtle"]||"#343943","--wb-raised":ui["surface.elevated"]||"#2c313a","--wb-accent":ui.accent||"#61afef","--wb-error":ui["status.error"]||"#e06c75","--wb-success":ui["status.success"]||"#98c379","--wb-warning":ui["status.warning"]||"#e5c07b"};
  const fallback = {keyword:"#c678dd", type:"#e5c07b", variable:"#e06c75", function:"#61afef",
    string:"#98c379", number:"#d19a66", operator:"#56b6c2", comment:"#7f848e"};
  for (const [key, color] of Object.entries(fallback)) values["--md-" + key] = theme.syntax?.[key] || color;
  for(const [key,value]of Object.entries(values))document.documentElement.style.setProperty(key,value);
  document.documentElement.dataset.appearance=theme.appearance || "dark";
}
function renderToolbar() {
  const tasks = state.tasks || [], launches = state.launches || [];
  const task = tasks.find((item: AnyRecord) => item.id === state.selectedTask);
  const launch = launches.find((item: AnyRecord) => item.id === state.selectedLaunch);
  const running = !!state.taskRunning, debugState = state.debug?.state || "inactive";
  if (!changed("toolbar", [state.workspace, task, tasks[0]?.id, running, launch, launches.length, debugState, !!state.activeID])) return;

  const path = state.workspace?.path || "";
  const project = path ? state.workspace.name || basename(path) : "Workspace";
  $("wb-project-name").textContent = project;
  $("wb-project-button").title = path || "Workspace menu";
  $("wb-project-button").setAttribute("aria-label", path ? `Workspace menu, ${project}` : "Workspace menu");

  $("wb-build-group").hidden = !tasks.length && !running;
  const build = $("wb-build-button") as HTMLButtonElement;
  const defaultBuild = task?.providerAction === "build" && task.id === tasks[0]?.id;
  const taskLabel = defaultBuild ? "Build" : task?.label || "Build";
  setToolbarButton(build, running ? "stop" : "build", running ? "Cancel" : taskLabel,
    running ? "Cancel running task" : task ? `${task.label} · ⌘B` : "Choose a build task");
  build.disabled = !running && !task;
  $("wb-task-button").title = task ? `Choose build task · ${task.label}` : "Choose build task";

  const debug = $("wb-debug-button") as HTMLButtonElement;
  const active = ["starting", "running", "stopped", "terminating"].includes(debugState);
  $("wb-debug-group").hidden = !state.activeID && !tasks.length && !launches.length && !active;
  $("wb-debug-group").classList.toggle("is-active", active);
  debug.dataset.action = debugState === "running" ? "woody.debug.pause" : "woody.debug.start";
  debug.disabled = debugState === "starting" || debugState === "terminating";
  switch (debugState) {
    case "starting": setToolbarButton(debug, "debug", "Starting…", "Starting debugger"); break;
    case "terminating": setToolbarButton(debug, "stop", "Stopping…", "Stopping debugger"); break;
    case "running": setToolbarButton(debug, "pause", "Pause", "Pause debugging"); break;
    case "stopped": setToolbarButton(debug, "play", "Continue", "Continue debugging · F5"); break;
    default: setToolbarButton(debug, "debug", "Debug", `${launch?.name || "Start Debugging"} · F5`);
  }
}
function setToolbarButton(button: HTMLButtonElement, symbol: string, label: string, title: string) {
  const glyph = button.querySelector<HTMLElement>("[data-solar-icon]")!;
  glyph.dataset.solarIcon = symbol;
  hydrateSolarIcons(glyph);
  button.querySelector(".wb-toolbar-label")!.textContent = label;
  button.title = title;
}
function renderTabs() {
  const documents = state.documents || [];
  if (!changed("tabs", [documents, state.activeID, document.documentElement.dataset.appearance])) return;
  const tabs = $("wb-document-tabs");
  const previousActive = tabs.querySelector<HTMLElement>(".is-active")?.dataset.document;
  const focused = document.activeElement as HTMLElement | null;
  const focusedId = focused?.closest<HTMLElement>("[data-document]")?.dataset.document;
  const focusClose = focused?.matches("[data-close-document]");
  tabs.innerHTML = documents.map((doc: any) => {
    const active = doc.id === state.activeID || doc.active;
    const id = esc(doc.id), title = esc(doc.title || basename(doc.path));
    return `<div class="wb-document-tab ${active ? "is-active" : ""}" role="tab" aria-selected="${!!active}" tabindex="0" data-document="${id}" title="${esc(doc.path || doc.title)}">
      ${fileIcon(doc.path || doc.title || "", doc.language)}<span class="wb-tab-label">${title}</span>
      ${doc.readOnly ? '<span class="wb-tab-readonly" title="Read-only">Read only</span>' : ""}
      <button type="button" class="wb-tab-close ${doc.dirty ? "is-dirty" : ""}" data-close-document="${id}" aria-label="Close ${title}" title="${doc.dirty ? "Unsaved changes · " : ""}Close">${doc.dirty ? '<span class="wb-dirty-dot"></span>' : ""}${tabCloseIcon}</button>
    </div>`;
  }).join("");
  tabReordering?.refresh();
  if (focusedId) {
    const attribute = focusClose ? "data-close-document" : "data-document";
    tabs.querySelector<HTMLElement>(`[${attribute}="${CSS.escape(focusedId)}"]`)?.focus({preventScroll:true});
  }
  const active = tabs.querySelector<HTMLElement>(".is-active");
  if (active?.dataset.document !== previousActive && !tabs.classList.contains("is-reordering")) {
    active?.scrollIntoView({block:"nearest",inline:"nearest"});
  }
}
function renderWelcome() {
  const welcome = $("wb-welcome");
  welcome.hidden = !!state.documents?.length;
  const hasWorkspace = !!state.workspace?.path;
  if (welcome.hidden || !changed("welcome", hasWorkspace)) return;

  const primary = hasWorkspace
    ? {id:"woody.files.quickOpen", label:"Quick Open…", icon:"search", shortcut:"⌘ P", keys:"Meta+P"}
    : {id:"woody.workspace.open", label:"Open Folder…", icon:"folder", shortcut:"⇧ ⌘ O", keys:"Meta+Shift+O"};
  const actions = [
    primary,
    {id:"woody.file.open", label:"Open File…", icon:"file", shortcut:"⌘ O", keys:"Meta+O"},
    {id:"woody.file.new", label:"New File", icon:"plus", shortcut:"⌘ N", keys:"Meta+N"},
    {id:"woody.commands.showPalette", label:"Command Palette", icon:"command", shortcut:"⇧ ⌘ P", keys:"Meta+Shift+P"}
  ];
  welcome.innerHTML = `<section class="wb-welcome-content" aria-labelledby="wb-welcome-title">
    <div class="wb-welcome-symbol">${icon(hasWorkspace ? "fileCode" : "folder")}</div>
    <h2 id="wb-welcome-title">${hasWorkspace ? "No file open" : "Start editing"}</h2>
    <div class="wb-welcome-actions">
      ${actions.map((action, index) => `<button type="button" class="wb-welcome-action${index === 0 ? " is-primary" : ""}" data-action="${action.id}" aria-keyshortcuts="${action.keys}">
        ${icon(action.icon)}<span>${action.label}</span><kbd aria-hidden="true">${action.shortcut}</kbd>
      </button>`).join("")}
    </div>
  </section>`;
}
function renderBreadcrumbs() {
  const doc=activeDocument(),debug=state.debug || {},root=state.workspace?.path || "";if(!changed("breadcrumbs",[doc?.id,doc?.path,doc?.title,doc?.large,doc?.readOnly,root,debug.state]))return;
  const path:string=doc?.path || "",relative:string=root&&path.startsWith(root+"/")?path.slice(root.length+1):"";
  const parents=relative.split("/").slice(0,-1).filter(Boolean);
  $("wb-breadcrumbs").hidden=!parents.length;
  $("wb-breadcrumb-path").innerHTML=parents.map(part=>`<span>${esc(part)}</span>`).join(icon("chevron"));
  $("wb-breadcrumb-path").title=parents.join("/");
  $("wb-debug-controls").hidden=!["running","stopped","starting"].includes(debug.state);
  $("wb-debug-controls").innerHTML=`${button("Step Over · F10","step","woody.debug.next",debug.state!=="stopped"?"disabled":"")}${button("Step Into · F11","arrowDown","woody.debug.stepIn",debug.state!=="stopped"?"disabled":"")}${button("Step Out · ⇧F11","arrowUp","woody.debug.stepOut",debug.state!=="stopped"?"disabled":"")}${button("Stop Debugging · ⇧F5","debugStop","woody.debug.stop")}`;
  const banner=$("wb-range-banner");banner.hidden=!doc?.readOnly&&!doc?.large;banner.innerHTML=doc?.readOnly ? `${icon("info")}<span>Read-only preview · First 4 MiB</span><button data-action="woody.editor.openFull">Open Full File</button>`:`${icon("info")}<span>Large file · Lightweight editing</span>`;
}
function renderSidebar() {
  const id=currentSidebar(),visible=sidebarVisible();$("wb-sidebar").hidden=!visible;$("wb-sidebar-resizer").hidden=!visible;
  for(const button of document.querySelectorAll<HTMLElement>("[data-sidebar]")){const selected=button.dataset.sidebar===id&&visible;button.classList.toggle("is-active",selected);button.setAttribute("aria-pressed",String(selected));}
  $("wb-sidebar-title").textContent=({files:"Explorer",search:"Search",debug:"Run and Debug"}as AnyRecord)[id]||"Explorer";
  for(const page of document.querySelectorAll<HTMLElement>(".wb-sidebar-page"))page.hidden=page.id!==`wb-sidebar-${id}`;
  $("wb-sidebar-new-file").hidden=id!=="files";
  if(id==="files")renderFiles();else if(id==="search")renderSearch();else if(id==="debug")renderDebug();
  renderESP();
}
function renderFiles() {
  const focusedFile=(document.activeElement as HTMLElement)?.closest<HTMLElement>("[data-file]")?.dataset.file;
  if(!changed("files",[state.files,state.workspace,activeDocument()?.path,Array.from(expandedDirectories),document.documentElement.dataset.appearance]))return;
  const root = state.workspace?.path ? state.workspace : null;
  const tree = $("wb-file-tree");
  tree.setAttribute("aria-label", root ? `Files in ${root.name || basename(root.path)}` : "Workspace files");
  const rows:string[]=[];
  const walk=(files:any[],depth:number)=>{for(const file of files || []){const path=file.path||file.url||"",directory=!!file.directory,expanded=expandedDirectories.has(path)?expandedDirectories.get(path):!!file.expanded;
    const name = file.name || basename(path);
    rows.push(`<button type="button" role="treeitem" aria-level="${depth+1}" ${directory?`aria-expanded="${expanded}"`:""} class="wb-tree-row ${activeDocument()?.path===path?"is-active":""}" style="--depth:${depth}" data-file="${esc(path)}" data-directory="${directory}" title="${esc(path)}"><span class="wb-tree-arrow">${directory?icon(expanded?"down":"chevron"):""}</span>${directory ? folderIcon(path || name, !!expanded) : fileIcon(path || name, file.language)}<span class="wb-tree-label">${esc(name)}</span></button>`);
    if(directory&&expanded){if(Array.isArray(file.children))walk(file.children,depth+1);else rows.push(`<div class="wb-tree-loading" style="--depth:${depth+1}">Loading…</div>`);}
  }};walk(state.files || [],0);
  tree.innerHTML=rows.join("") || `<div class="wb-sidebar-empty">${root?"No files in this folder.":"Open a folder to browse files."}${!root?'<button class="wb-text-button" data-action="woody.workspace.open">Open Folder…</button>':""}</div>`;
  if(focusedFile)Array.from(tree.querySelectorAll<HTMLElement>("[data-file]")).find(row=>row.dataset.file===focusedFile)?.focus();
}
function renderSearch() {
  const search=state.search || {};if(!changed("search",search))return;
  const input=$("wb-search-input") as HTMLInputElement;if(document.activeElement!==input && typeof search.query==="string"){searchDraft=search.query;input.value=searchDraft;}
  const results=search.results || [];
  $("wb-search-summary").textContent=search.searching?"Searching…":results.length?`${results.length} results`:searchDraft?"No matches":"Search text in your workspace";
  $("wb-search-results").innerHTML=results.map((hit:any)=>`<button class="wb-search-hit" data-open-path="${esc(hit.path||hit.url)}" data-line="${Number(hit.line)||1}"><span class="wb-search-hit-title">${esc(basename(hit.path||hit.url))}<span>${Number(hit.line)||1}</span></span><span class="wb-search-hit-preview">${esc(hit.text||"")}</span></button>`).join("");
}
function renderDebug() {
  const debug=state.debug || {};if(!changed("debug",[debug,state.launches,state.selectedLaunch,Array.from(expandedVariables)]))return;
  const launches=state.launches || [],selected=launches.find((x:any)=>x.id===state.selectedLaunch);
  $("wb-debug-launch").innerHTML=`<span>${esc(selected?.name||"Automatic Configuration")}</span>${icon("down")}`;
  const active=["starting","running","stopped","terminating"].includes(debug.state);
  $("wb-debug-state").hidden=!active&&debug.state!=="failed";
  $("wb-debug-state").textContent=({starting:"Starting…",running:"Running",stopped:"Paused",terminating:"Stopping…",failed:"Failed"}as AnyRecord)[debug.state]||"";
  $("wb-debug-start-row").hidden=active;
  $("wb-debug-start").innerHTML=`${icon(debug.state==="stopped"?"play":"debug")}<span>${debug.state==="stopped"?"Continue":"Start Debugging"}</span>`;
  const frames=debug.frames || debug.stackFrames || [];
  $("wb-debug-frames-heading").hidden=!frames.length;
  $("wb-debug-frames").hidden=!frames.length;
  $("wb-debug-frames").innerHTML=frames.map((frame:any)=>`<button class="wb-frame ${debug.selectedFrame===frame.id?"is-active":""}" data-frame="${Number(frame.id)}"><span>${esc(frame.name)}</span><small>${esc(basename(frame.path||""))}${frame.line?`:${frame.line}`:""}</small></button>`).join("");
  const scopes=debug.scopes || [],selectedScope=scopes.find((s:any)=>(s.variablesReference||s.reference)===debug.selectedScope) || scopes.find((s:any)=>!s.expensive) || scopes[0];
  $("wb-debug-scope").hidden=scopes.length<2;$("wb-debug-scope").innerHTML=`<span>${esc(selectedScope?.name||"Locals")}</span>${icon("down")}`;
  const variableRows:string[]=[];
  const variable=(item:any,depth=0)=>{const reference=Number(item.variablesReference||item.reference||0),expanded=expandedVariables.has(reference),children=item.children || debug.variableChildren?.[reference] || debug.children?.[reference];variableRows.push(`<div class="wb-variable" style="--depth:${depth}"><button class="wb-variable-row" ${reference>0?`data-variable="${reference}"`:"disabled"} title="${esc(item.type||item.name)}"><span class="wb-variable-arrow">${reference>0?icon(expanded?"down":"chevron"):""}</span><span class="wb-variable-name">${esc(item.name)}</span><span class="wb-variable-value">${esc(item.value)}</span></button></div>`);if(expanded&&Array.isArray(children))children.forEach((x:any)=>variable(x,depth+1));};
  (debug.variables || []).forEach((x:any)=>variable(x));
  $("wb-debug-variables-heading").hidden=!variableRows.length;
  $("wb-debug-variables").hidden=!variableRows.length;
  $("wb-debug-variables").innerHTML=variableRows.join("");
  const breakpoints:any[]=[];if(Array.isArray(debug.breakpoints))breakpoints.push(...debug.breakpoints);else for(const [path,lines]of Object.entries(debug.breakpoints || {}))for(const line of lines as any[])breakpoints.push(typeof line==="object"?{path,...line}:{path,line});
  $("wb-breakpoint-count").textContent=breakpoints.length?String(breakpoints.length):"";
  $("wb-debug-breakpoints-heading").hidden=!breakpoints.length;
  $("wb-debug-breakpoints").innerHTML=breakpoints.map((bp:any)=>`<div class="wb-breakpoint-row">${icon("dot","wb-breakpoint-dot")}<button data-open-path="${esc(bp.path)}" data-line="${Number(bp.line)}">${esc(basename(bp.path))}<span>:${Number(bp.line)}</span></button><button class="wb-icon-button" data-remove-breakpoint="${esc(bp.path)}" data-line="${Number(bp.line)}" title="Remove breakpoint" aria-label="Remove breakpoint">${icon("close")}</button></div>`).join("") || `<p class="wb-help wb-debug-empty">No breakpoints.</p>`;
}
function renderExtensions() {
  const list = document.getElementById("wb-extension-list");
  if (!list || !changed("extensions", [state.extensions, extensionQuery])) return;
  const focused = document.activeElement;
  const controlAttribute = focused?.hasAttribute("data-extension-menu") ? "data-extension-menu" : "data-extension-toggle";
  const focusedExtension = focused?.getAttribute(controlAttribute);
  const query=extensionQuery.toLowerCase(),extensions=(state.extensions || []).filter((item:any)=>!query||`${item.name} ${item.id} ${item.runtime}`.toLowerCase().includes(query));
  list.innerHTML=extensions.map((item:any)=>`<article class="wb-extension" data-extension="${esc(item.id)}"><div class="wb-extension-title">${icon(item.runtime==="declarative"?"settings":"extensions")}<strong>${esc(item.name||item.id)}</strong><button class="wb-icon-button" data-extension-menu="${esc(item.id)}" data-menu aria-haspopup="menu" title="Extension actions" aria-label="Actions for ${esc(item.name||item.id)}">${icon("more")}</button></div><div class="wb-extension-description">${esc(item.description||item.id)}</div><div class="wb-extension-meta"><span>${esc(item.runtime==="declarative"?"Theme":item.runtime==="quickjs"?"QuickJS":"Go")} · ${esc(item.version||"")}</span><span class="wb-extension-state ${item.state==="failed"?"is-error":""}">${esc(item.enabled===false?"Disabled":item.state==="declarative"?"Loaded":item.state==="active"?"Active":item.state==="failed"?"Failed":"Ready")}</span><button class="wb-mini-button" data-extension-toggle="${esc(item.id)}" data-enabled="${item.enabled!==false}">${item.enabled===false?"Enable":"Disable"}</button></div>${(item.lastError||item.error)?`<p class="wb-inline-error">${esc(item.lastError||item.error)}</p>`:""}</article>`).join("") || `<p class="wb-help">${extensionQuery?"No matching extensions.":"No extensions installed."}</p>`;
  if (focusedExtension) list.querySelector<HTMLElement>(`[${controlAttribute}="${CSS.escape(focusedExtension)}"]`)?.focus({preventScroll:true});
}
function renderESP() {
  const serial=state.serial || {},enabled=!!serial.enabled;$("wb-esp-context").hidden=!enabled || !["files","debug"].includes(currentSidebar());if(!enabled||!changed("esp",serial))return;
  $("wb-esp-context").innerHTML=`<div class="wb-section-header"><span>${icon("serial")} ESP-IDF</span>${button("Refresh serial ports","refresh","esp.refresh")}</div><button class="wb-field-select" data-menu="sdk" title="${esc(serial.sdk||"Select SDK")}">${icon("folder")}<span>${esc(basename(serial.sdk)||"Select SDK…")}</span>${icon("down")}</button><div class="wb-esp-target"><button class="wb-field-select" data-menu="chip"><span>${esc(serial.chip||"Select chip")}</span>${icon("down")}</button><button class="wb-mini-button" data-action="esp.setTarget">Set</button></div><button class="wb-field-select" data-menu="serial-port"><span>${esc(basename(serial.selectedDevice)||"Select serial port")}</span>${icon("down")}</button><label class="wb-compact-label">OpenOCD board<input class="wb-text-input" data-board-input value="${esc(serial.board||"")}" placeholder="board/esp32s3-builtin.cfg"></label><div class="wb-button-row"><button class="wb-button" data-action="woody.esp.flash">${icon("arrowDown")}Flash</button><button class="wb-button" data-action="woody.esp.monitor">${icon("serial")}Monitor</button></div>`;
  $("wb-esp-context").querySelector<HTMLInputElement>("[data-board-input]")?.addEventListener("change",e=>emit("setBoard",{value:(e.target as HTMLInputElement).value}));
}
const standardPanels=["Problems","Build","Debug Console","Terminal","Serial"];
function panelTabs() {
  const active=currentTab(),tabs:string[]=[];
  if((state.problems||[]).length||active==="Problems")tabs.push("Problems");
  if((state.tasks||[]).length||state.taskRunning||outputs.get("Build")||active==="Build")tabs.push("Build");
  if(["starting","running","stopped","terminating","failed"].includes(state.debug?.state)||outputs.get("Debug Console")||active==="Debug Console")tabs.push("Debug Console");
  tabs.push("Terminal");
  if(state.serial?.enabled)tabs.push("Serial");
  if(!standardPanels.includes(active))tabs.push("Output");
  return tabs;
}
function renderPanel() {
  const panel=state.panel || {},visible=!!panel.visible,tab=currentTab();$("wb-bottom-panel").hidden=!visible;$("wb-panel-resizer").hidden=!visible;
  const isSerial=tab==="Serial"&&!!state.serial?.enabled,isTerminal=tab==="Terminal",isProblems=tab==="Problems";
  $("wb-terminal-container").hidden=!isTerminal;$("wb-serial-container").hidden=!isSerial;$("wb-problems-container").hidden=!isProblems;$("wb-output-container").hidden=isTerminal||isSerial||isProblems;
  $("wb-evaluate-form").hidden=tab!=="Debug Console";$("wb-clear-output").hidden=isTerminal||isSerial||isProblems;$("wb-new-terminal").hidden=!isTerminal;
  const tabs=panelTabs(),standard=tabs.includes(tab),selected=standard?tab:"Output";
  if(changed("panel-tabs",[tabs,selected,(state.problems||[]).length]))$("wb-panel-tabs").innerHTML=tabs.map(name=>`<button class="wb-panel-tab ${name===selected?"is-active":""}" role="tab" aria-selected="${name===selected}" data-panel-tab="${esc(name)}" title="${name==="Serial"?"ESP-IDF serial monitor · device connection required":esc(name)}" aria-label="${esc(name)}">${esc(name==="Debug Console"?"Debug":name)}${name==="Problems"&&(state.problems||[]).length?`<span class="wb-count">${state.problems.length}</span>`:""}</button>`).join("");
  const channelButton=$("wb-output-channel");channelButton.hidden=selected!=="Output";channelButton.innerHTML=`<span>${esc(tab==="Output"?"Choose output channel":tab)}</span>${icon("down")}`;
  if(isProblems)renderProblems();else if(!isTerminal&&!isSerial)paintOutput();
  $("wb-serial-hint").hidden=true; // Terminal module owns the serial connection/empty state.
  if(changed("panel-layout",[visible,tab]))notifyLayout();
}
function renderProblems() {
  const problems=state.problems || [];if(!changed("problems",problems))return;
  $("wb-problems-container").innerHTML=problems.length?problems.map((item:any)=>`<button class="wb-problem-row" data-open-path="${esc(item.path||item.url)}" data-line="${item.line||1}" data-column="${item.column||1}">${icon(item.severity===1?"error":"warning",item.severity===1?"wb-error":"wb-warning")}<span class="wb-problem-message">${esc(item.message)}</span><span class="wb-problem-location">${esc(basename(item.path||item.url))}:${item.line||1}</span><span class="wb-problem-source">${esc(item.source||"")}</span></button>`).join(""):`<div class="wb-panel-empty">${icon("check","wb-success")}<span>No problems reported</span></div>`;
}
export function receiveWorkbenchOutput(message: {channel: string; text?: string; append?: string|boolean; reset?: boolean}) {
  const channel=message.channel;if(!channel)return;
  const previous=outputs.get(channel)||"";
  let text=typeof message.append==="string" ? previous+message.append : message.append===true ? previous+(message.text||"") : message.reset ? message.text||"" : message.text??previous;
  if(text.length>1024*1024){text="[Earlier output removed from display]\n"+text.slice(-1024*1024);if(/[\uDC00-\uDFFF]/.test(text.charAt(0)))text=text.slice(1);}
  if(text===previous)return;outputs.set(channel,text);outputRevisions.set(channel,(outputRevisions.get(channel)||0)+1);
  if(initialized&&!!previous!==!!text)renderPanel();
  if(initialized&&state.panel?.visible && currentTab()===channel && !outputPaint)outputPaint=setTimeout(()=>{outputPaint=null;paintOutput();},34);
}
function paintOutput() {
  const channel=currentTab(),revision=outputRevisions.get(channel)||0;if(paintedOutput.channel===channel&&paintedOutput.revision===revision)return;
  const raw=outputs.get(channel)||"",text=raw.replace(/\x1b\[[0-?]*[ -/]*[@-~]/g,"").replace(/\r(?=\n)/g,"");
  const output=$("wb-output-text"),scroll=$("wb-output-container"),atEnd=scroll.scrollTop+scroll.clientHeight>=scroll.scrollHeight-35||paintedOutput.channel!==channel;
  if(channel===paintedOutput.channel&&text.startsWith(paintedOutput.text))output.append(document.createTextNode(text.slice(paintedOutput.text.length)));else output.textContent=text;
  $("wb-output-empty").hidden=!!text;$("wb-output-empty").textContent=channel==="Build"?"Build output appears here. ⌘B to build the selected target.":channel==="Debug Console"?"Debugger messages and expression results appear here.":"No output in this channel.";
  paintedOutput={channel,revision,text};if(atEnd)scroll.scrollTop=scroll.scrollHeight;
}
const languageNames: Record<string,string> = {plaintext:"Plain Text", markdown:"Markdown", c:"C", cpp:"C++", swift:"Swift", go:"Go", python:"Python", javascript:"JavaScript", javascriptreact:"JSX", typescript:"TypeScript", typescriptreact:"TSX", json:"JSON", cmake:"CMake", "cmake-cache":"CMake Cache"};
function fileTypeLabel(doc: AnyRecord) {
  const language = languageNames[doc.language] || doc.language || "Plain Text";
  if (doc.language === "c" || doc.language === "cpp") {
    if (/\.(?:h|hh|hpp|hxx|h\+\+)$/i.test(doc.title)) return language + " header";
    if (/\.(?:c|cc|cpp|cxx|c\+\+)$/i.test(doc.title)) return language + " source";
  }
  return language;
}

function fileEncoding(doc: AnyRecord) {
  return (doc.encoding || "UTF-8") + (doc.hasBOM ? " with BOM" : "");
}
function renderStatus() {
  const status = state.status || {}, doc = activeDocument();
  const counts = [0, 0, 0];
  for (const item of state.problems || []) counts[item.severity === 1 ? 0 : item.severity === 2 ? 1 : 2]++;
  if (changed("status-problems", counts)) {
    const button = $("wb-status-problems"), labels: string[] = [];
    button.hidden = !counts.some(Boolean);
    button.innerHTML = counts.map((count, index) => {
      if (!count) return "";
      const name = ["error", "warning", "notice"][index];
      labels.push(`${count} ${name}${count === 1 ? "" : "s"}`);
      return `${icon(index === 2 ? "info" : name, "wb-" + name)}<span>${count}</span>`;
    }).join("");
    button.title = "Open Problems · " + labels.join(", ");
    button.setAttribute("aria-label", button.title);
  }
  if (!changed("status", [status, doc?.id, doc?.title, doc?.language, doc?.encoding, doc?.hasBOM, doc?.lineEnding, state.taskRunning, state.taskState, state.debug?.state])) return;
  const warning = !!doc && /missing|not installed|failed|unavailable|stopped \(-?[1-9]\d*\)/i.test(status.service || "");
  const trigger = $("wb-status-details");
  const details = doc ? `File details · ${fileTypeLabel(doc)}` : "Workspace details";
  trigger.title = warning ? `${details} · ${status.service}` : details;
  trigger.setAttribute("aria-label", trigger.title);
  trigger.classList.toggle("is-warning", warning);
  const debug = ({running:"Debugging", stopped:"Paused", starting:"Starting debugger", terminating:"Stopping debugger"} as Record<string,string>)[state.debug?.state];
  $("wb-status-debug").hidden = !debug;
  $("wb-status-debug").lastElementChild!.textContent = debug || "";
  const format = doc ? [(doc.encoding || "UTF-8") !== "UTF-8" || doc.hasBOM ? fileEncoding(doc) : "", (doc.lineEnding || "LF") !== "LF" ? doc.lineEnding : ""].filter(Boolean).join(" · ") : "";
  const values = {"wb-status-format":format, "wb-status-task":state.taskRunning ? state.taskState || "Working…" : "",
    "wb-status-detail":status.detail || "", "wb-status-cursor":doc ? status.cursor || "Ln 1, Col 1" : ""};
  for (const [id, value] of Object.entries(values)) {
    const node = $(id); node.hidden = !value; node.textContent = value;
    if (id !== "wb-status-cursor") node.title = value;
  }
}
function openStatusMenu(invoker: HTMLElement) {
  const doc = activeDocument();
  const theme = state.settings?.themes?.find((t: AnyRecord) => t.id === state.settings?.values?.["appearance.theme"])?.name || state.theme?.name;
  const rows = [...(doc ? [["File type", fileTypeLabel(doc)], ["Text format", `${fileEncoding(doc)} · ${doc.lineEnding || "LF"}`]] : []),
    ...(theme ? [["Theme", theme]] : []), ...(doc && state.status?.service ? [["Language service", state.status.service]] : [])];
  const facts = document.createElement("dl");
  facts.className = "wb-file-facts"; facts.id = "wb-file-facts";
  for (const [label, value] of rows) {
    const term = document.createElement("dt"), description = document.createElement("dd");
    term.textContent = label; description.textContent = value; facts.append(term, description);
  }
  showMenu($("wb-status-details"), [
    {label:"Language Tools…", icon:"tools", action:()=>command("woody.language.tools")},
    {label:"Problems", icon:"warning", action:()=>setPanel("Problems")},
    {label:state.panel?.visible ? "Hide Bottom Panel" : "Show Bottom Panel", icon:"panel", shortcut:"⌘J", action:()=>command("woody.panel.toggle")}
  ], {invoker, description:rows.length ? facts : undefined});
}

function handleClick(event: MouseEvent) {
  const target=event.target as HTMLElement;
  if(target.closest("#wb-file-name-backdrop"))return;
  const actionButton=target.closest<HTMLElement>("[data-action]");
  if(actionButton){const action=actionButton.dataset.action!;if((actionButton as HTMLButtonElement).disabled)return;
    const local:Record<string,()=>void>={"build.primary":()=>command(state.taskRunning?"woody.task.cancel":"woody.build"),"panel.close":()=>{setPanel(currentTab(),false);focusEditor();},"output.clear":()=>{const channel=currentTab();receiveWorkbenchOutput({channel,text:""});emit("clearOutput",{channel});},"output.revealLogs":()=>emit("revealLogs",{}),"terminal.new":()=>{setPanel("Terminal");emit("terminal.select",{session:"shell"});},"esp.refresh":()=>emit("refreshSerialPorts",{}),"esp.setTarget":()=>emit("setESPTarget",{}),"palette.close":()=>closePalette(),"settings.close":()=>closeSettings(),"error.dismiss":()=>emit("dismissError",{}),"keybindings.apply":()=>saveKeybindings(false),"keybindings.open":()=>saveKeybindings(true),"settings.openJSON":()=>emit("openSettingsJSON",{}),"theme.create":()=>emit("createTheme",{}),"theme.edit":()=>emit("editTheme",{})};
    if(local[action])local[action]();else command(action);return;
  }
  const sidebar=target.closest<HTMLElement>("[data-sidebar]");if(sidebar){changeSidebar(sidebar.dataset.sidebar!);return;}
  const closeDoc=target.closest<HTMLElement>("[data-close-document]");if(closeDoc){event.stopPropagation();emit("closeDocument",{id:closeDoc.dataset.closeDocument});return;}
  const documentTab=target.closest<HTMLElement>("[data-document]");if(documentTab){emit("activateDocument",{id:documentTab.dataset.document});return;}
  const file=target.closest<HTMLElement>("[data-file]");if(file){const path=file.dataset.file!;if(file.dataset.directory==="true"){const expanded=file.getAttribute("aria-expanded")!=="true";expandedDirectories.set(path,expanded);emit("expandDirectory",{path,expanded});renderFiles();}else emit("openFile",{path});return;}
  const openPath=target.closest<HTMLElement>("[data-open-path]");if(openPath){emit("openFile",{path:openPath.dataset.openPath,line:Number(openPath.dataset.line)||1,column:Number(openPath.dataset.column)||1});return;}
  const panel=target.closest<HTMLElement>("[data-panel-tab]");if(panel){const tab=panel.dataset.panelTab!;if(tab==="Output"){openOutputMenu(panel);}else setPanel(tab);return;}
  const frame=target.closest<HTMLElement>("[data-frame]");if(frame){emit("selectFrame",{id:Number(frame.dataset.frame)});return;}
  const variable=target.closest<HTMLElement>("[data-variable]");if(variable){const reference=Number(variable.dataset.variable);if(expandedVariables.has(reference))expandedVariables.delete(reference);else{expandedVariables.add(reference);emit("expandVariable",{reference});}renderDebug();return;}
  const removeBreakpoint=target.closest<HTMLElement>("[data-remove-breakpoint]");if(removeBreakpoint){emit("toggleBreakpoint",{path:removeBreakpoint.dataset.removeBreakpoint,line:Number(removeBreakpoint.dataset.line)});return;}
  const toggle=target.closest<HTMLElement>("[data-extension-toggle]");if(toggle){emit("extension",{op:toggle.dataset.enabled==="true"?"disable":"enable",id:toggle.dataset.extensionToggle});return;}
  const extensionMenu=target.closest<HTMLElement>("[data-extension-menu]");if(extensionMenu){openExtensionMenu(extensionMenu,extensionMenu.dataset.extensionMenu!);return;}
  const settingsTabButton = target.closest<HTMLElement>("[data-settings-tab]");
  if (settingsTabButton) {
    const tab = settingsTabButton.dataset.settingsTab!;
    state.settingsTab = tab;
    emit("setSettingsTab", {tab});
    renderModal(true);
    $("wb-settings-tabs").querySelector<HTMLElement>(".is-active")?.focus();
    return;
  }
  const tool=target.closest<HTMLElement>("[data-tool-install]");if(tool){emit("tool.install",{kind:tool.dataset.toolInstall});return;}
  const debuggerInstaller=target.closest<HTMLElement>("[data-debugger-install]");if(debuggerInstaller){emit("debugger.install",{kind:debuggerInstaller.dataset.debuggerInstall});return;}
  const chooseTool=target.closest<HTMLElement>("[data-tool-choose]");if(chooseTool){emit("tool.choose",{kind:chooseTool.dataset.toolChoose});return;}
  const browse=target.closest<HTMLElement>("[data-settings-browse]");if(browse){emit("settingsPath",{key:browse.dataset.settingsBrowse,directory:browse.dataset.directory==="true"});return;}
  const paletteItem=target.closest<HTMLElement>("[data-palette-index]");if(paletteItem){paletteIndex=Number(paletteItem.dataset.paletteIndex);choosePaletteItem();return;}
  const menu=target.closest<HTMLElement>("[data-menu]");if(menu){event.stopPropagation();openNamedMenu(menu,menu.dataset.menu||"");return;}
  if(target.id==="wb-palette-backdrop")closePalette();
  if(target.id==="wb-settings-backdrop")closeSettings();
  if(target.id==="wb-error-backdrop")emit("dismissError",{});
}
function openNamedMenu(anchor: HTMLElement, name: string) {
  if(!$("wb-menu").hidden&&menuAnchor===anchor){closeMenu();return;}
  if (name === "status") { openStatusMenu(anchor); return; }
  if (name === "bar-more") { showMenu(anchor, barItems.overflow(anchor)); return; }
  if (name === "project") showMenu(anchor, [
    {label:"Open Folder…", icon:"folder", shortcut:"⌘⇧O", action:()=>command("woody.workspace.open")},
    {label:"Open File…", icon:"file", shortcut:"⌘O", action:()=>command("woody.file.open")},
    ...(state.workspace?.path ? [{label:"Reveal in Finder", icon:"external", action:()=>emit("fileAction",{op:"reveal",path:state.workspace.path})}] : []),
    {separator:true},
    {label:"Command Palette…", icon:"command", shortcut:"⌘⇧P", action:()=>command("woody.commands.showPalette")}
  ]);
  else if (name === "tasks") showMenu(anchor, [
    ...(state.tasks || []).map((task: AnyRecord) => ({
      label:task.label, selected:task.id === state.selectedTask, action:()=>emit("selectTask",{id:task.id})
    })),
    {separator:true},
    {label:"Edit Build Tasks…", icon:"settings", action:()=>command("woody.workspace.tasks")}
  ]);
  else if (name === "run") {
    const active = ["starting", "running", "stopped", "terminating"].includes(state.debug?.state);
    showMenu(anchor, [
      {label:"Build and Run", icon:"play", disabled:!state.selectedTask || state.taskRunning, action:()=>command("woody.run")},
      ...(active ? [{label:"Stop Debugging", icon:"debugStop", shortcut:"⇧F5", disabled:state.debug.state === "terminating", action:()=>command("woody.debug.stop")}] : []),
      {separator:true},
      ...(state.launches || []).map((launch: AnyRecord) => ({
        label:launch.name, selected:launch.id === state.selectedLaunch, disabled:active,
        action:()=>command("woody.debug.start", {launchID:launch.id})
      })),
      {separator:true},
      {label:"Edit Debug Configurations…", icon:"settings", action:()=>command("woody.workspace.launch")}
    ]);
  }
  else if(name==="launch")showMenu(anchor,[{label:"Automatic Configuration",selected:!state.selectedLaunch,action:()=>emit("selectLaunch",{id:""})},...(state.launches||[]).map((launch:any)=>({label:launch.name,selected:launch.id===state.selectedLaunch,action:()=>emit("selectLaunch",{id:launch.id})})),{separator:true},{label:"Edit launch.json…",action:()=>command("woody.workspace.launch")}]);
  else if(name==="scope")showMenu(anchor,(state.debug?.scopes||[]).map((scope:any)=>({label:scope.name,selected:(scope.variablesReference||scope.reference)===state.debug?.selectedScope,action:()=>emit("selectScope",{reference:scope.variablesReference||scope.reference})})));
  else if(name==="sidebar")showMenu(anchor,[{label:"New File",icon:"file",shortcut:"⌘N",action:()=>command("woody.file.new")},{label:"Open Folder…",icon:"folder",action:()=>command("woody.workspace.open")},{label:"Refresh",icon:"refresh",action:()=>emit("refreshWorkspace",{})},{separator:true},{label:"Hide Sidebar",action:()=>{state.sidebarVisible=false;emit("setSidebar",{id:currentSidebar(),visible:false});renderSidebar();notifyLayout();}}]);
  else if(name==="panel-views"){
    const panels=["Problems","Build","Debug Console","Terminal",...(state.serial?.enabled?["Serial"]:[])];
    const channels=(state.panel?.channels||[]).filter((channel:string)=>!standardPanels.includes(channel));
    showMenu(anchor,[...panels.map(tab=>({label:tab==="Serial"?"Serial Monitor":tab,icon:tab==="Terminal"?"terminal":tab==="Problems"?"warning":tab==="Build"?"build":tab==="Serial"?"serial":"debug",selected:tab===currentTab(),action:()=>setPanel(tab)})),...(channels.length?[{separator:true}]:[]),...channels.map((channel:string)=>({label:channel,selected:channel===currentTab(),action:()=>setPanel(channel)})),{separator:true},{label:"Reveal Saved Logs",icon:"folder",action:()=>emit("revealLogs",{})}]);
  }
  else if(name==="output")openOutputMenu(anchor);
  else if(name==="serial-port")showMenu(anchor,[{label:"Choose serial port",selected:!state.serial?.selectedDevice,action:()=>emit("selectDevice",{path:""})},...(state.serial?.ports||[]).map((port:any)=>{const path=typeof port==="string"?port:port.path;return{label:basename(path),detail:path,selected:path===state.serial?.selectedDevice,action:()=>emit("selectDevice",{path})};}),{separator:true},{label:"Refresh Ports",icon:"refresh",action:()=>emit("refreshSerialPorts",{})}]);
  else if(name==="chip")showMenu(anchor,(state.serial?.targets||[]).map((chip:any)=>({label:typeof chip==="string"?chip:chip.id,selected:chip===state.serial?.chip,action:()=>emit("selectChip",{id:typeof chip==="string"?chip:chip.id})})));
  else if(name==="sdk")showMenu(anchor,[{label:"Select ESP-IDF SDK…",icon:"folder",action:()=>command("woody.esp.configure")},{label:"Menuconfig",icon:"settings",action:()=>command("woody.esp.menuconfig")}]);
  else if(name==="theme")showMenu(anchor,(state.settings?.themes||[]).map((theme:any)=>({label:theme.name,selected:theme.id===state.settings?.values?.["appearance.theme"],action:()=>emit("setting",{key:"appearance.theme",value:theme.id})})));
  else if(name==="autosave")showMenu(anchor,[{label:"Off",selected:state.settings?.values?.["files.autoSave"]!=="afterDelay",action:()=>emit("setting",{key:"files.autoSave",value:"off"})},{label:"After one second",selected:state.settings?.values?.["files.autoSave"]==="afterDelay",action:()=>emit("setting",{key:"files.autoSave",value:"afterDelay"})}]);
  else if(name==="bindingsScope")showMenu(anchor,[{label:"User",selected:keybindingsScope==="user",action:()=>{keybindingsScope="user";renderModal(true);}},{label:"Workspace",selected:keybindingsScope==="workspace",disabled:!state.workspace,action:()=>{keybindingsScope="workspace";renderModal(true);}}]);
}
function openOutputMenu(anchor:HTMLElement) {const channels=(state.panel?.channels||[]).filter((name:string)=>!standardPanels.includes(name));showMenu(anchor,channels.length?channels.map((channel:string)=>({label:channel,selected:channel===currentTab(),action:()=>setPanel(channel)})):[{label:"No additional output channels",disabled:true}]);}
function openExtensionMenu(anchor:HTMLElement,id:string) {
  const extension=(state.extensions||[]).find((item:any)=>item.id===id);if(!extension)return;
  const commands=extension.commands || (state.commands||[]).filter((x:any)=>x.id?.startsWith(id+"."));
  showMenu(anchor, [
    ...commands.map((item:any)=>({label:item.title||item.id,icon:"play",action:()=>{closeSettings();command(item.id);}})),
    ...(commands.length?[{separator:true}]:[]),
    {label:extension.enabled===false?"Enable":"Disable",action:()=>emit("extension",{op:extension.enabled===false?"enable":"disable",id})},
    {label:"Show Extension Output",action:()=>{closeSettings();setPanel("Extensions");}},
    {label:"Reveal in Finder",icon:"external",action:()=>emit("extension",{op:"reveal",id})},
    ...(extension.state==="failed"?[{label:"Retry Activation",icon:"refresh",action:()=>emit("extension",{op:"activate",id})}]:[]),
    ...(extension.canUninstall||extension.userInstalled?[{separator:true},{label:"Uninstall…",icon:"trash",action:()=>emit("extension",{op:"uninstall",id})}]:[])
  ]);
}
export function documentViewActions(documentID: string, language: string): DocumentViewAction[] {
  const {split, previewDocument} = editorLayout();
  const actions: DocumentViewAction[] = [];
  if (language === "markdown") {
    const visible = previewDocument === documentID;
    actions.push({
      label: visible ? "Hide Markdown Preview" : "Show Markdown Preview", shortcut: "⌘⇧V",
      action: () => command("woody.editor.markdownPreview", {documentID, visible: !visible})
    });
  }
  actions.push({
    label: split ? "Close Split" : "Split Editor", shortcut: "⌘\\",
    action: () => command("woody.editor.split", {documentID, visible: !split})
  });
  return actions;
}

function openDocumentMenu(tab: HTMLElement, point?: MouseEvent) {
  const id = tab.dataset.document!;
  const documents = state.documents || [];
  const index = documents.findIndex((doc: any) => doc.id === id);
  if (index < 0) return;
  const doc = documents[index];
  const move = (before: string | null) => {
    tab.focus({preventScroll:true});
    emit("reorderDocument", {id, before});
  };
  showMenu(tab, [
    ...documentViewActions(id, doc.language),
    {separator:true},
    {label:"Save",shortcut:"⌘S",action:()=>emit("documentAction",{op:"save",id})},
    {label:"Save As…",shortcut:"⌘⇧S",action:()=>emit("documentAction",{op:"saveAs",id})},
    {separator:true},
    {label:"Reveal in Finder",icon:"external",disabled:!doc.path,action:()=>emit("documentAction",{op:"reveal",id})},
    {label:"Copy Path",icon:"copy",disabled:!doc.path,action:()=>emit("documentAction",{op:"copyPath",id})},
    {separator:true},
    {label:"Move Tab Left",disabled:index===0,action:()=>move(documents[index-1].id)},
    {label:"Move Tab Right",disabled:index===documents.length-1,action:()=>move(documents[index+2]?.id ?? null)},
    {separator:true},
    {label:"Close",shortcut:"⌘W",action:()=>emit("closeDocument",{id})},
    {label:"Close Other Tabs",disabled:documents.length<2,action:()=>emit("documentAction",{op:"closeOthers",id})},
    {label:"Close All Tabs",action:()=>emit("documentAction",{op:"closeAll",id})}
  ], {point});
}
function handleContextMenu(event:MouseEvent) {
  if(event.defaultPrevented)return;
  const target=event.target as HTMLElement;
  const statusButton = target.closest<HTMLElement>("#wb-status-details, #wb-status-cursor");
  if (statusButton) {
    event.preventDefault();
    openStatusMenu(statusButton);
    return;
  }
  if(target.closest(".cm-editor,.cm-tooltip,.woody-hover,.xterm,#terminal-host,#serial-terminal-host"))return;
  const tab=target.closest<HTMLElement>("[data-document]");
  if(tab){event.preventDefault();openDocumentMenu(tab,event);return;}
  const preview = target.closest<HTMLElement>("#wb-markdown-preview");
  if (preview && !target.closest("a[href],img") && window.getSelection()?.isCollapsed !== false) {
    const {previewDocument} = editorLayout();
    if (previewDocument) {
      event.preventDefault();
      showMenu(preview, documentViewActions(previewDocument, "markdown"), {point:event});
    }
    return;
  }
  const file=target.closest<HTMLElement>("[data-file]");
  if(file){event.preventDefault();const path=file.dataset.file!,directory=file.dataset.directory==="true";showMenu(file,[...(!directory?[{label:"Open",icon:"file",action:()=>emit("openFile",{path})},{label:"Open to the Side",icon:"split",action:()=>emit("fileAction",{op:"openToSide",path})},{separator:true}]:[{label:"New File…",icon:"plus",action:()=>promptFileName("newFile",path)},{label:"New Folder…",icon:"folder",action:()=>promptFileName("newFolder",path)},{separator:true}]),{label:"Reveal in Finder",icon:"external",action:()=>emit("fileAction",{op:"reveal",path})},{label:"Copy Path",icon:"copy",action:()=>emit("fileAction",{op:"copyPath",path})},{separator:true},{label:"Rename…",action:()=>promptFileName("rename",path)}],{point:event});return;}
  const extension=target.closest<HTMLElement>("[data-extension]");if(extension){event.preventDefault();openExtensionMenu(extension,extension.dataset.extension!);return;}
  if(target.closest("#wb-output-container")){event.preventDefault();const selectedText=window.getSelection()?.toString()||"";showMenu($("wb-output-container"),[{label:"Copy Selection",icon:"copy",disabled:!selectedText,action:()=>emit("copyText",{text:selectedText})},{label:"Select All",shortcut:"⌘A",action:()=>{const range=document.createRange();range.selectNodeContents($("wb-output-text"));window.getSelection()?.removeAllRanges();window.getSelection()?.addRange(range);}},{separator:true},{label:"Clear Display",icon:"trash",action:()=>{receiveWorkbenchOutput({channel:currentTab(),text:""});emit("clearOutput",{channel:currentTab()});paintOutput();}},{label:"Reveal Saved Logs",icon:"folder",action:()=>emit("revealLogs",{})}],{point:event});}
}
function showMenu(anchor:HTMLElement,items:MenuItem[],options:{point?:MouseEvent;description?:HTMLElement;focusKey?:string;invoker?:HTMLElement} = {}) {
  const {point, description, focusKey, invoker = anchor} = options;
  closeMenu(false);
  const toolbar = !!anchor.closest("#wb-toolbar");
  const status = !!anchor.closest("#wb-statusbar");
  menuAnchor=anchor;anchor.setAttribute("aria-haspopup","menu");anchor.setAttribute("aria-expanded","true");
  restoreFocus=toolbar || status ? invoker : document.activeElement as HTMLElement;
  const menu=$("wb-menu");menu.replaceChildren();menu.hidden=false;
  menu.classList.toggle("wb-toolbar-menu", toolbar || status);
  if (description) { menu.append(description); menu.setAttribute("aria-describedby", description.id); }
  else menu.removeAttribute("aria-describedby");
  if (toolbar || status) menu.setAttribute("aria-label", anchor.getAttribute("aria-label")!);
  else menu.removeAttribute("aria-label");
  let count=0;
  for (const item of items) {
    if (item.separator) {
      if (count && menu.lastElementChild?.tagName !== "HR") menu.append(document.createElement("hr"));
      continue;
    }
    count++;
    const row = document.createElement("button");
    row.type = "button";row.role = "menuitem";row.disabled = !!item.disabled;row.className = "wb-menu-item";
    if (item.key) row.dataset.itemKey = item.key;
    if (item.tooltip) row.title = item.tooltip;
    if (item.readout) row.classList.add("wb-menu-readout");
    if (toolbar && item.selected !== undefined) {
      row.role = "menuitemradio";
      row.setAttribute("aria-checked", String(item.selected));
      row.title = item.label || "";
    }
    row.innerHTML=`<span class="wb-menu-icon">${item.selected?icon("check"):item.icon?icon(item.icon):""}</span><span class="wb-menu-label">${esc(item.label)}${item.detail?`<small>${esc(item.detail)}</small>`:""}</span>${item.shortcut?`<kbd>${esc(item.shortcut)}</kbd>`:""}`;
    row.onclick = () => { closeMenu(toolbar || status); item.action?.(); };
    menu.append(row);
  }
  while(menu.lastElementChild?.tagName==="HR")menu.lastElementChild.remove();
  if(!count){const empty=document.createElement("span");empty.className="wb-menu-empty";empty.textContent="No options available";menu.append(empty);}
  const group=anchor.closest(".wb-split-button");
  const bounds=(group || invoker).getBoundingClientRect();menu.style.left="0px";menu.style.top="0px";
  const width=menu.offsetWidth,height=menu.offsetHeight,x=point?.clientX??(group?bounds.right-width:bounds.left),y=point?.clientY??(status?bounds.top-height-4:bounds.bottom+4);
  menu.style.left=`${Math.max(6,Math.min(x,window.innerWidth-width-6))}px`;menu.style.top=`${Math.max(6,Math.min(y,window.innerHeight-height-6))}px`;
  const previous = focusKey && Array.from(menu.querySelectorAll<HTMLButtonElement>("button:not(:disabled)")).find(row => row.dataset.itemKey === focusKey);
  const first = previous || menu.querySelector<HTMLButtonElement>('[aria-checked="true"]:not(:disabled)') || menu.querySelector<HTMLButtonElement>("button:not(:disabled)");
  first?.focus();
}
function closeMenu(restore=true){if(!initialized)return;const wasOpen=!$("wb-menu").hidden;$("wb-menu").hidden=true;menuAnchor?.setAttribute("aria-expanded","false");menuAnchor=null;if(wasOpen&&restore&&restoreFocus?.isConnected)restoreFocus.focus();}
function handleKeyDown(event:KeyboardEvent) {
  if(document.getElementById("wb-file-name-backdrop"))return;
  const statusButton = (event.target as HTMLElement).closest<HTMLElement>("#wb-status-details, #wb-status-cursor");
  if (statusButton && (event.key === "ContextMenu" || (event.shiftKey && event.key === "F10"))) {
    event.preventDefault(); event.stopPropagation(); openStatusMenu(statusButton); return;
  }
  const menuTrigger=(event.target as HTMLElement).closest<HTMLElement>("[data-menu]");
  if($("wb-menu").hidden&&menuTrigger&&["ArrowDown","Enter"," "].includes(event.key)){event.preventDefault();event.stopPropagation();if(menuTrigger.dataset.extensionMenu)openExtensionMenu(menuTrigger,menuTrigger.dataset.extensionMenu);else openNamedMenu(menuTrigger,menuTrigger.dataset.menu||"");return;}
  if(!$("wb-menu").hidden){const items=Array.from($("wb-menu").querySelectorAll<HTMLButtonElement>("button:not(:disabled)")),index=items.indexOf(document.activeElement as HTMLButtonElement);if(event.key==="Escape"){event.preventDefault();event.stopPropagation();closeMenu();}else if(event.key==="ArrowDown"||event.key==="ArrowUp"){event.preventDefault();event.stopPropagation();items[(index+(event.key==="ArrowDown"?1:-1)+items.length)%items.length]?.focus();}else if(event.key==="Tab"){closeMenu(false);}return;}
  if(state.paletteVisible){if(event.key==="Escape"){event.preventDefault();event.stopPropagation();closePalette();}else if(event.key==="ArrowDown"||event.key==="ArrowUp"){event.preventDefault();event.stopPropagation();paletteIndex=Math.max(0,Math.min(paletteItems().length-1,paletteIndex+(event.key==="ArrowDown"?1:-1)));renderPaletteResults();}else if(event.key==="Enter"){event.preventDefault();event.stopPropagation();choosePaletteItem();}trapFocus(event,$("wb-palette"));return;}
  const modal=state.errorMessage?$("wb-error-dialog"):state.settingsVisible?$("wb-settings-dialog"):null;
  if(modal){if(event.key==="Escape"){event.preventDefault();event.stopPropagation();if(state.errorMessage)emit("dismissError",{});else closeSettings();}trapFocus(event,modal);return;}
  const treeRow=(event.target as HTMLElement).closest<HTMLElement>("#wb-file-tree [data-file]");
  if(treeRow&&["ArrowUp","ArrowDown","ArrowLeft","ArrowRight","Home","End","Enter"," "].includes(event.key)){
    event.preventDefault();event.stopPropagation();const rows=Array.from($("wb-file-tree").querySelectorAll<HTMLElement>("[data-file]")),index=rows.indexOf(treeRow),level=Number(treeRow.getAttribute("aria-level"))||1;
    const focus=(row:HTMLElement|undefined)=>{row?.focus();row?.scrollIntoView({block:"nearest"});};
    if(event.key==="ArrowDown")focus(rows[Math.min(rows.length-1,index+1)]);
    else if(event.key==="ArrowUp")focus(rows[Math.max(0,index-1)]);
    else if(event.key==="Home")focus(rows[0]);
    else if(event.key==="End")focus(rows[rows.length-1]);
    else if(event.key==="ArrowRight"){if(treeRow.dataset.directory==="true"&&treeRow.getAttribute("aria-expanded")!=="true")treeRow.click();else if(Number(rows[index+1]?.getAttribute("aria-level"))>level)focus(rows[index+1]);}
    else if(event.key==="ArrowLeft"){if(treeRow.dataset.directory==="true"&&treeRow.getAttribute("aria-expanded")==="true")treeRow.click();else{for(let i=index-1;i>=0;i--)if(Number(rows[i].getAttribute("aria-level"))<level){focus(rows[i]);break;}}}
    else treeRow.click();return;
  }
  const tab=(event.target as HTMLElement).closest<HTMLElement>("[data-document]");
  if(tab && event.target === tab) {
    if(event.key === "ContextMenu" || (event.shiftKey && event.key === "F10")) {
      event.preventDefault(); event.stopPropagation(); openDocumentMenu(tab); return;
    }
    if(event.key === "Enter" || event.key === " ") {
      event.preventDefault(); emit("activateDocument",{id:tab.dataset.document}); return;
    }
  }
  if((event.metaKey||event.ctrlKey)&&event.key.toLowerCase()==="a"&&(event.target as HTMLElement).closest("#wb-output-container")){event.preventDefault();const range=document.createRange();range.selectNodeContents($("wb-output-text"));window.getSelection()?.removeAllRanges();window.getSelection()?.addRange(range);}
}
function trapFocus(event:KeyboardEvent,container:HTMLElement){if(event.key!=="Tab")return;const nodes=Array.from(container.querySelectorAll<HTMLElement>('button:not(:disabled), input:not(:disabled), textarea:not(:disabled), [tabindex="0"]')).filter(x=>x.offsetParent!==null),first=nodes[0],last=nodes[nodes.length-1];if(event.shiftKey&&document.activeElement===first){event.preventDefault();last?.focus();}else if(!event.shiftKey&&document.activeElement===last){event.preventDefault();first?.focus();}}
function paletteItems(){const query=paletteQuery.trim().toLowerCase();if(state.quickOpen)return(state.fileIndex||[]).map((x:any)=>typeof x==="string"?{path:x,name:basename(x)}:x).filter((file:any)=>!query||String(file.path||file.name).toLowerCase().includes(query)).slice(0,80);return(state.commands||[]).filter((item:any)=>!query||`${item.category||""} ${item.title||item.id}`.toLowerCase().includes(query)).slice(0,80);}
function renderPalette(){const visible=!!state.paletteVisible,wasHidden=$("wb-palette-backdrop").hidden;$("wb-palette-backdrop").hidden=!visible;if(!visible)return;if(wasHidden){paletteQuery="";paletteIndex=0;const input=$("wb-palette-input") as HTMLInputElement;input.value="";input.placeholder=state.quickOpen?"Search files by name…":"Type a command…";$("wb-palette-kind").innerHTML=icon(state.quickOpen?"search":"command");requestAnimationFrame(()=>input.focus());}if(changed("palette",[state.quickOpen,state.fileIndex,state.commands,paletteQuery,paletteIndex,visible,document.documentElement.dataset.appearance]))renderPaletteResults();}
function renderPaletteResults(){const items=paletteItems();paletteIndex=Math.max(0,Math.min(paletteIndex,items.length-1));$("wb-palette-results").innerHTML=items.map((item:any,index:number)=>`<button class="wb-palette-item ${index===paletteIndex?"is-selected":""}" data-palette-index="${index}" role="option" aria-selected="${index===paletteIndex}">${state.quickOpen ? fileIcon(item.path || item.name || "") : ""}<span>${!state.quickOpen&&item.category?`<small>${esc(item.category)}:</small> `:""}${esc(state.quickOpen?item.name||basename(item.path):item.title||item.id)}</span><small>${esc(state.quickOpen?String(item.path).replace((state.workspace?.path||"")+"/",""):item.shortcut||"")}</small></button>`).join("")||'<div class="wb-palette-empty">No matching results</div>';$("wb-palette-count").textContent=state.quickOpen?"Files in workspace":`${items.length} commands`;$("wb-palette-results").querySelector(".is-selected")?.scrollIntoView({block:"nearest"});}
function choosePaletteItem(){const item=paletteItems()[paletteIndex];if(!item)return;if(state.quickOpen)emit("openFile",{path:item.path});else command(item.id);closePalette();}
function closePalette(){state.paletteVisible=false;$("wb-palette-backdrop").hidden=true;emit("closePalette",{});focusEditor();}
function closeSettings(){state.settingsVisible=false;$("wb-settings-backdrop").hidden=true;emit("closeSettings",{});focusEditor();}

function settingInput(key:string,label:string,placeholder="",type="text",bounds?:[number,number]) {const value=state.settings?.values?.[key]??"";return `<label class="wb-setting-row"><span>${esc(label)}</span><input class="wb-text-input ${type==="number"?"wb-number-input":""}" type="${type}" data-setting="${esc(key)}" value="${esc(value)}" placeholder="${esc(placeholder)}" ${bounds?`min="${bounds[0]}" max="${bounds[1]}" step="1"`:""}></label>`;}
function settingToggle(key:string,label:string,detail:string) {return `<label class="wb-toggle-row"><span><strong>${esc(label)}</strong><small>${esc(detail)}</small></span><input type="checkbox" role="switch" class="wb-switch" data-setting="${esc(key)}" ${state.settings?.values?.[key]?"checked":""}></label>`;}
const bindingDrafts=new Map<string,string>();
function languageToolSettings(values: AnyRecord) {
  const rows = (state.tools || []).map((tool: AnyRecord) => {
    const name = tool.title || tool.kind;
    const server = tool.kind === "sourcekit" ? "sourcekit-lsp" : tool.kind;
    const pathKey = `languageServers.${server}.path`;
    const installing = state.settings?.installingTool;
    const canInstall = !tool.available && ["pylsp", "gopls", "typescript-native"].includes(tool.kind);
    return `<div class="wb-language-tool">
      <div class="wb-tool-row">
        <span class="wb-status-dot ${tool.available ? "" : "is-warning"}" aria-hidden="true"></span>
        <div class="wb-tool-description">
          <strong>${esc(name)}</strong>
          <span title="${esc(tool.detail)}">${esc(tool.available ? "Available" : tool.detail || "Not installed")}</span>
        </div>
        ${canInstall ? `<button class="wb-button" data-tool-install="${esc(tool.kind)}" aria-label="Install ${esc(name)}" ${installing ? "disabled" : ""}>${installing === tool.kind ? "Installing…" : "Install"}</button>` : ""}
      </div>
      <div class="wb-setting-row wb-path-row"><div>
        <input class="wb-text-input" data-setting="${esc(pathKey)}" aria-label="${esc(name)} executable path" value="${esc(values[pathKey] || "")}" placeholder="${esc(tool.path || "Automatic")}">
        <button class="wb-icon-button" data-tool-choose="${esc(tool.kind)}" title="Choose executable" aria-label="Choose ${esc(name)} executable">${icon("folder")}</button>
      </div></div>
    </div>`;
  }).join("");
  return `<section class="wb-settings-section">
    <div class="wb-language-tools-heading"><h3>Language Tools</h3>${button("Restart Language Services", "refresh", "woody.language.restart")}</div>
    ${rows || '<p class="wb-help">Finding language tools…</p>'}
  </section>`;
}
function renderModal(force=false) {
  const settings = !!state.settingsVisible;
  const settingsTab = state.settingsTab || "editor";
  const wasSettingsHidden = $("wb-settings-backdrop").hidden;
  $("wb-settings-backdrop").hidden = !settings;
  if(settings){
    const showingExtensions = settingsTab === "extensions";
    const data = showingExtensions ? [settingsTab] : [settingsTab,state.settings,keybindingsScope,state.tools];
    $("wb-settings-footer").hidden = showingExtensions;
    const switchingTab = $("wb-settings-tabs").querySelector<HTMLElement>(".is-active")?.dataset.settingsTab !== settingsTab;
    const content=$("wb-settings-content"),focused=content.contains(document.activeElement)&&!!(document.activeElement as HTMLElement)?.matches("input,textarea");
    if (force || switchingTab || wasSettingsHidden || (!focused && changed("settings", data))) {
      rendered.set("settings",renderSignature(data));
      if (switchingTab) $("wb-settings-tabs").innerHTML=[["editor","Editor","file"],["appearance","Appearance","settings"],["keybindings","Keybindings","keyboard"],["tools","Tools","tools"],["extensions","Extensions","extensions"]].map(([id,label,ic])=>`<button class="${settingsTab===id?"is-active":""}" data-settings-tab="${id}">${icon(ic)}${label}</button>`).join("");
      const values=state.settings?.values||{};
      if(settingsTab==="editor")content.innerHTML=`<section class="wb-settings-section"><h3>Text and layout</h3>${settingInput("editor.fontFamily","Font family","SFMono-Regular, Menlo, monospace") }<div class="wb-setting-columns">${settingInput("editor.fontSize","Font size (px)","14","number",[8,48])}${settingInput("editor.lineHeight","Line height (px)","22","number",[10,96])}</div>${settingToggle("editor.lineWrapping","Wrap long lines","Keep long lines within the editor width.")}</section><section class="wb-settings-section"><h3>Indentation</h3>${settingInput("editor.tabSize","Tab width","4","number",[1,16])}${settingToggle("editor.indentWithTabs","Indent with tabs","Use tabs instead of spaces for indentation.")}</section><section class="wb-settings-section"><h3>Files</h3><div class="wb-setting-row"><span>Auto-save</span><button class="wb-field-select" data-menu="autosave"><span>${values["files.autoSave"]==="afterDelay"?"After one second":"Off"}</span>${icon("down")}</button></div><p class="wb-help">Auto-save applies to files that already have a location.</p></section>`;
      else if(settingsTab==="appearance")content.innerHTML=`<section class="wb-settings-section"><h3>Color theme</h3><button class="wb-field-select" data-menu="theme"><span>${esc(state.settings?.themes?.find((t:any)=>t.id===values["appearance.theme"])?.name||"One Dark Pro")}</span>${icon("down")}</button><div class="wb-button-row wb-settings-actions"><button class="wb-button" data-action="woody.theme.import">Import Theme…</button><button class="wb-button" data-action="theme.create">Create from Current…</button><button class="wb-text-button" data-action="theme.edit">Edit Theme JSON</button></div></section><section class="wb-settings-section"><h3>Preview</h3><div class="wb-theme-preview"><code><span style="color:${esc(state.theme?.syntax?.keyword||"#c678dd")}">const</span> <span style="color:${esc(state.theme?.syntax?.variable||"#e06c75")}">message</span> = <span style="color:${esc(state.theme?.syntax?.string||"#98c379")}">"Hello, Woody"</span>;</code><div class="wb-theme-swatches">${["keyword","function","string","number","type","comment"].map(token=>`<span><i style="background:${esc(state.theme?.syntax?.[token]||"#abb2bf")}"></i>${token}</span>`).join("")}</div></div><p class="wb-help">The same theme tokens style the workspace and editor. Theme changes preserve documents and undo.</p></section>`;
      else if(settingsTab==="keybindings"){
        const bindings=state.settings?.keybindings || {},draft=bindingDrafts.get(keybindingsScope)??bindings[keybindingsScope]??'{\n  "version": "1",\n  "bindings": []\n}';
        const records=bindings.records || [],counts=new Map<string,number>();records.forEach((r:any)=>counts.set(r.key,(counts.get(r.key)||0)+1));
        content.innerHTML=`<section class="wb-settings-section"><div class="wb-keybindings-heading"><h3>Keyboard shortcuts</h3><button class="wb-field-select" data-menu="bindingsScope"><span>${keybindingsScope==="user"?"User":"Workspace"}</span>${icon("down")}</button></div><p class="wb-help">User → workspace → extension → default. Conditions determine which binding applies.</p><textarea id="wb-keybindings-editor" class="wb-json-editor" spellcheck="false" aria-label="Keybindings JSON">${esc(draft)}</textarea><div class="wb-button-row"><button class="wb-button wb-primary" data-action="keybindings.apply">Apply</button><button class="wb-button" data-action="keybindings.open">Apply and Open in Editor</button><span id="wb-keybindings-message" class="wb-help" role="status"></span></div></section><section class="wb-settings-section"><h3>Binding sources</h3><div class="wb-binding-list">${records.map((r:any)=>`<div class="wb-binding-record"><kbd>${esc(r.key)}</kbd><span>${esc(r.command)}${r.when||r.condition?`<small>${esc(r.when||r.condition)}</small>`:""}</span><small>${esc(r.source||"")}${r.disabled?" · disabled":""}${counts.get(r.key)!>1?" · shared":""}</small></div>`).join("")||'<p class="wb-help">Default shortcuts are available from the application menus.</p>'}</div></section>`;
        ($("wb-keybindings-editor") as HTMLTextAreaElement).addEventListener("input",event=>bindingDrafts.set(keybindingsScope,(event.target as HTMLTextAreaElement).value));
      } else if (showingExtensions) {
        content.innerHTML = `<section class="wb-settings-section">
          <div class="wb-extension-toolbar">
            <input id="wb-extension-search" class="wb-text-input" placeholder="Search installed extensions" aria-label="Search extensions" spellcheck="false" value="${esc(extensionQuery)}">
            <button type="button" class="wb-button" data-action="woody.plugins.install" aria-label="Install Local Extension">Install Local…</button>
          </div>
          <div id="wb-extension-list"></div>
        </section>`;
        rendered.delete("extensions");
      }else{
        const paths:Array<[string,string,string,boolean]>=[["python.interpreter","Python interpreter","Project environment or python3",false],["idf.path","ESP-IDF SDK","Choose the SDK directory",true],["idf.board","OpenOCD board profile","board/esp32s3-builtin.cfg",false]];
        content.innerHTML=`${languageToolSettings(values)}<section class="wb-settings-section"><h3>Project and SDK</h3>${paths.map(([key,label,placeholder,directory])=>`<label class="wb-setting-row wb-path-row"><span>${label}</span><div><input class="wb-text-input" data-setting="${key}" value="${esc(values[key]||"")}" placeholder="${placeholder}"><button class="wb-icon-button" data-settings-browse="${key}" data-directory="${directory}" title="Choose path" aria-label="Choose ${label}">${icon("folder")}</button></div></label>`).join("")}</section><section class="wb-settings-section"><h3>Build and debug tools</h3><div class="wb-setting-columns">${["cmake","ninja","swift","go","python","tsc","clang","clang++","lldb-dap","dlv","openocd","gdb"].map(name=>settingInput(`tools.${name}`,name,"Automatic")).join("")}</div><div class="wb-button-row"><button class="wb-button" data-debugger-install="python">Install Python Debugger</button><button class="wb-button" data-debugger-install="go">Install Delve</button></div></section>`;
      }
      if (wasSettingsHidden || switchingTab) content.scrollTop = 0;
      const error=state.settings?.error;$("wb-settings-message").textContent=error||"Changes save automatically. Keyboard shortcut changes require Apply.";$("wb-settings-message").classList.toggle("wb-error",!!error);
    }
    if (showingExtensions) renderExtensions();
    if(wasSettingsHidden)requestAnimationFrame(()=>$("wb-settings-dialog").querySelector<HTMLElement>("button")?.focus());
  }
}
function handleSettingChange(event:Event){const input=event.target as HTMLInputElement,key=input.dataset.setting;if(!key)return;let value:any=input.type==="checkbox"?input.checked:input.type==="number"?Number(input.value):input.value.trim();if(input.type==="number"){if(!Number.isFinite(value))return;value=Math.max(Number(input.min),Math.min(Number(input.max),value));input.value=String(value);}emit("setting",{key,value});}
function saveKeybindings(openInEditor:boolean){const textarea=$("wb-keybindings-editor") as HTMLTextAreaElement|null;if(!textarea)return;const json=textarea.value;const message=$("wb-keybindings-message");try{const object=JSON.parse(json);if(object.version!=="1"||!Array.isArray(object.bindings))throw new Error('Use version "1" and a bindings array.');for(const binding of object.bindings)if(typeof binding.key!=="string"||!binding.key||typeof binding.command!=="string"||!binding.command)throw new Error("Each binding needs a key and command.");emit("keybindings.save",{scope:keybindingsScope,json,openInEditor});message.textContent="Applying…";message.classList.remove("wb-error");}catch(error){message.textContent=(error as Error).message;message.classList.add("wb-error");}}
function renderError(){const visible=!!state.errorMessage,wasHidden=$("wb-error-backdrop").hidden;$("wb-error-backdrop").hidden=!visible;if(!visible)return;$("wb-error-message").textContent=state.errorMessage;if(wasHidden)requestAnimationFrame(()=>$("wb-error-dialog").querySelector<HTMLElement>("button")?.focus());}
function installResize(handle:HTMLElement,kind:"sidebar"|"panel") {
  handle.addEventListener("pointerdown",event=>{if(event.button!==0)return;event.preventDefault();closeMenu(false);const origin=kind==="sidebar"?event.clientX:event.clientY,start=kind==="sidebar"?sidebarWidth:panelHeight;handle.setPointerCapture(event.pointerId);document.body.dataset.resizing=kind;
    const move=(e:PointerEvent)=>{if(kind==="sidebar"){sidebarWidth=Math.max(164,Math.min(360,start+e.clientX-origin));document.documentElement.style.setProperty("--wb-sidebar-width",`${sidebarWidth}px`);}else{panelHeight=Math.max(110,Math.min(window.innerHeight*.6,start+origin-e.clientY));document.documentElement.style.setProperty("--wb-panel-height",`${panelHeight}px`);}};
    const end=(e:PointerEvent)=>{handle.removeEventListener("pointermove",move);handle.removeEventListener("pointerup",end);handle.removeEventListener("pointercancel",end);if(handle.hasPointerCapture(e.pointerId))handle.releasePointerCapture(e.pointerId);delete document.body.dataset.resizing;emit("layout",{sidebarWidth,panelHeight});notifyLayout();};
    handle.addEventListener("pointermove",move);handle.addEventListener("pointerup",end);handle.addEventListener("pointercancel",end);
  });
  handle.addEventListener("keydown",event=>{const delta=event.shiftKey?20:8;if(kind==="sidebar"&&["ArrowLeft","ArrowRight"].includes(event.key)){event.preventDefault();sidebarWidth=Math.max(164,Math.min(360,sidebarWidth+(event.key==="ArrowRight"?delta:-delta)));document.documentElement.style.setProperty("--wb-sidebar-width",`${sidebarWidth}px`);notifyLayout();}else if(kind==="panel"&&["ArrowUp","ArrowDown"].includes(event.key)){event.preventDefault();panelHeight=Math.max(110,Math.min(window.innerHeight*.6,panelHeight+(event.key==="ArrowUp"?delta:-delta)));document.documentElement.style.setProperty("--wb-panel-height",`${panelHeight}px`);notifyLayout();}});
}
function installWindowDrag(){const toolbar=$("wb-toolbar");toolbar.addEventListener("pointerdown",event=>{if(event.button!==0||(event.target as HTMLElement).closest("button,input,a,[data-no-drag]"))return;const id=event.pointerId;toolbar.setPointerCapture(id);emit("window.dragStart",{screenX:event.screenX,screenY:event.screenY});const move=(e:PointerEvent)=>emit("window.dragMove",{screenX:e.screenX,screenY:e.screenY});const end=(e:PointerEvent)=>{toolbar.removeEventListener("pointermove",move);toolbar.removeEventListener("pointerup",end);toolbar.removeEventListener("pointercancel",end);if(toolbar.hasPointerCapture(id))toolbar.releasePointerCapture(id);emit("window.dragEnd",{screenX:e.screenX,screenY:e.screenY});};toolbar.addEventListener("pointermove",move);toolbar.addEventListener("pointerup",end);toolbar.addEventListener("pointercancel",end);});toolbar.addEventListener("dblclick",event=>{if(!(event.target as HTMLElement).closest("button,input,a"))emit("window.zoom",{});});}

export function workbenchSnapshot(){return{sidebarVisible:sidebarVisible(),sidebar:currentSidebar(),panelVisible:!!state.panel?.visible,panelTab:currentTab(),toolbarHeight:$("wb-toolbar").getBoundingClientRect().height,sidebarWidth:$("wb-sidebar").hidden?0:$("wb-sidebar").getBoundingClientRect().width,tabsHeight:$("wb-tabs-row").getBoundingClientRect().height,breadcrumbHeight:$("wb-breadcrumbs").getBoundingClientRect().height,statusHeight:$("wb-statusbar").getBoundingClientRect().height,serialVisible:!!state.serial?.enabled,visiblePanelTabs:panelTabs(),nativeSelectCount:document.querySelectorAll("select").length,outputChannels:Array.from(outputs.keys()),activeFocus:lastFocus};}

function promptFileName(op:"newFile"|"newFolder"|"rename",path:string) {
  document.getElementById("wb-file-name-backdrop")?.remove();closeMenu(false);
  const backdrop=document.createElement("div");backdrop.id="wb-file-name-backdrop";backdrop.className="wb-modal-backdrop";
  const title=op==="rename"?"Rename":op==="newFolder"?"New Folder":"New File";
  backdrop.innerHTML=`<form class="wb-modal wb-name-dialog" role="dialog" aria-modal="true" aria-labelledby="wb-file-name-title"><header class="wb-modal-header"><h2 id="wb-file-name-title">${title}</h2></header><div class="wb-name-dialog-content"><label class="wb-setting-row"><span>Name</span><input id="wb-file-name-input" class="wb-text-input" aria-label="${title} name" value="${esc(op==="rename"?basename(path):"")}" autocomplete="off" spellcheck="false"></label><p class="wb-help wb-name-path">${esc(op==="rename"?path.split("/").slice(0,-1).join("/"):path)}</p><p id="wb-file-name-error" class="wb-inline-error" role="status"></p></div><footer class="wb-name-dialog-actions"><button type="button" class="wb-button wb-name-cancel">Cancel</button><button type="submit" class="wb-button wb-primary">${op==="rename"?"Rename":"Create"}</button></footer></form>`;
  document.body.append(backdrop);const input=backdrop.querySelector<HTMLInputElement>("input")!;
  const close=()=>{backdrop.remove();focusEditor();};backdrop.querySelector<HTMLButtonElement>(".wb-name-cancel")!.onclick=close;
  backdrop.onclick=event=>{if(event.target===backdrop)close();};backdrop.onkeydown=event=>{if(event.key==="Escape"){event.preventDefault();event.stopPropagation();close();}trapFocus(event,backdrop);};
  backdrop.querySelector("form")!.onsubmit=event=>{event.preventDefault();const name=input.value.trim();if(!name||name==="."||name===".."||name.includes("/")||name.includes("\0")){backdrop.querySelector("#wb-file-name-error")!.textContent="Enter a name without path separators.";return;}emit("fileAction",{op,path,name});close();};
  input.focus();if(op==="rename"){const dot=input.value.lastIndexOf(".");input.setSelectionRange(0,dot>0?dot:input.value.length);}
}

function prepareMenuTriggers(){for(const node of document.querySelectorAll<HTMLElement>("[data-menu]")){node.setAttribute("aria-haspopup","menu");node.setAttribute("aria-expanded",String(menuAnchor===node&&!$("wb-menu").hidden));}}
