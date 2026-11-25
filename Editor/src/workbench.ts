/// <reference path="./workbench-css.d.ts" />
import "./workbench.css";

type AnyRecord = Record<string, any>;
type MenuItem = {label?: string; icon?: string; shortcut?: string; detail?: string; action?: () => void; disabled?: boolean; separator?: boolean; selected?: boolean};
type WorkbenchOptions = {emit: (action: string, payload?: any) => void};
let state: AnyRecord = {};
let emit: WorkbenchOptions["emit"] = () => {};
let initialized = false, menuAnchor: HTMLElement | null = null, restoreFocus: HTMLElement | null = null;
let searchDraft = "", extensionQuery = "", paletteQuery = "", paletteIndex = 0, settingsTab = "editor", keybindingsScope = "user";
let lastFocus = "", sidebarWidth = 208, panelHeight = 180;
const rendered = new Map<string, string>(), expandedDirectories = new Map<string, boolean>(), expandedVariables = new Set<number>();
const outputs = new Map<string, string>(), outputRevisions = new Map<string, number>();
let outputPaint: ReturnType<typeof setTimeout> | null = null, paintedOutput = {channel: "", revision: -1, text: ""};
const $ = (id: string) => document.getElementById(id)!;
const esc = (value: any) => String(value ?? "").replace(/[&<>"']/g, x => ({"&":"&amp;","<":"&lt;",">":"&gt;",'"':"&quot;","'":"&#39;"}[x]!));
const basename = (path: string) => String(path || "").split("/").filter(Boolean).pop() || "";
const fmt = (value: any) => typeof value === "string" ? value : JSON.stringify(value ?? "");
const icons: Record<string,string> = {
 file:'<path d="M9 3H5v18h14V8l-5-5H9Z"/><path d="M14 3v5h5"/>',
 folder:'<path d="M3 6h6l2 2h10v12H3V6Z"/>', search:'<circle cx="10.5" cy="10.5" r="6.5"/><path d="m16 16 5 5"/>',
 debug:'<path d="M8 9h8v8a4 4 0 0 1-8 0V9Zm2 0V6a2 2 0 0 1 4 0v3M12 10v11M4 10h4m8 0h4M4 16h4m8 0h4M7 4l3 3m7-3-3 3"/>',
 extensions:'<rect x="3" y="3" width="7" height="7" rx="1"/><rect x="14" y="3" width="7" height="7" rx="1"/><rect x="3" y="14" width="7" height="7" rx="1"/><rect x="14" y="14" width="7" height="7" rx="1"/>',
 settings:'<path d="m10 3-1 3-3 1-3 3 2 2-2 2 3 3 3 1 1 3h4l1-3 3-1 3-3-2-2 2-2-3-3-3-1-1-3h-4Z"/><circle cx="12" cy="12" r="3"/>',
 tools:'<path d="m14 6 4 4m-6-6a6 6 0 0 0-7 7L2 18l4 4 7-7a6 6 0 0 0 7-7l-4 4-4-4 4-4a6 6 0 0 0-4 0Z"/>',
 chevron:'<path d="m9 5 7 7-7 7"/>', down:'<path d="m6 9 6 6 6-6"/>', close:'<path d="m6 6 12 12M18 6 6 18"/>',
 play:'<path d="m8 4 12 8-12 8V4Z"/>', pause:'<path d="M8 5v14M16 5v14"/>', stop:'<rect x="6" y="6" width="12" height="12" rx="1"/>',
 build:'<path d="m14 3 7 7-3 3-3-3L6 21l-3-3L14 7l-3-3 3-1Z"/>', plus:'<path d="M12 4v16M4 12h16"/>',
 split:'<rect x="3" y="4" width="18" height="16" rx="1"/><path d="M12 4v16"/>', refresh:'<path d="M20 10a8 8 0 1 0-1 8M20 4v6h-6"/>',
 more:'<circle cx="5" cy="12" r="1"/><circle cx="12" cy="12" r="1"/><circle cx="19" cy="12" r="1"/>',
 terminal:'<path d="m4 6 6 6-6 6m9 0h7"/>', check:'<path d="m4 12 5 5L20 6"/>', error:'<circle cx="12" cy="12" r="9"/><path d="m8 8 8 8m0-8-8 8"/>',
 warning:'<path d="m12 3 10 18H2L12 3Zm0 6v5m0 3v1"/>', info:'<circle cx="12" cy="12" r="9"/><path d="M12 10v7m0-11v1"/>',
 copy:'<path d="M8 8H3v13h13v-5M8 3h13v13H8V3Z"/>', trash:'<path d="M3 6h18M9 6V3h6v3M6 6l1 15h10l1-15M10 10v7m4-7v7"/>',
 arrowDown:'<path d="M12 3v15m-6-6 6 6 6-6M4 21h16"/>', arrowUp:'<path d="M12 21V6m-6 6 6-6 6 6M4 3h16"/>',
 step:'<path d="M4 5h8a6 6 0 0 1 6 6v7m-5-5 5 5 4-5"/>', command:'<path d="M8 8V5a3 3 0 1 0-3 3h14a3 3 0 1 0-3-3v14a3 3 0 1 0 3-3H5a3 3 0 1 0 3 3V8Z"/>',
 keyboard:'<rect x="2" y="5" width="20" height="14" rx="2"/><path d="M5 9h1m3 0h1m3 0h1m3 0h1M5 13h1m3 0h1m3 0h1m3 0h1M7 16h10"/>',
 serial:'<path d="M8 3v5m8-5v5M5 8h14v6l-4 4v3H9v-3l-4-4V8Z"/>', panel:'<rect x="3" y="4" width="18" height="16" rx="1"/><path d="M3 14h18"/>',
 arrow:'<path d="M4 12h16m-6-6 6 6-6 6"/>', external:'<path d="M14 3h7v7m0-7-11 11M10 3H3v18h18v-7"/>',
 pin:'<path d="m7 3 10 0-2 7 4 4H5l4-4-2-7Zm5 11v7"/>', dot:'<circle cx="12" cy="12" r="4" fill="currentColor" stroke="none"/>'
};
export function workbenchIcon(name: string, className = ""): string { return `<svg class="wb-icon ${className}" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">${icons[name] || icons.file}</svg>`; }
const icon = workbenchIcon;
function button(label: string, name: string, action: string, extra = "") { return `<button type="button" class="wb-icon-button" data-action="${esc(action)}" title="${esc(label)}" aria-label="${esc(label)}" ${extra}>${icon(name)}</button>`; }
function changed(key: string, data: any) { const value=JSON.stringify(data);if(rendered.get(key)===value)return false;rendered.set(key,value);return true; }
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
function focusContext(target:HTMLElement){if(target.closest("#terminal-host,#serial-terminal-host"))return "terminal";if(target.closest("input,textarea,.cm-search,.wb-output")||target.closest("[contenteditable=true]")&&!target.closest(".cm-content"))return "input";return target.closest(".cm-editor,.cm-content")?"editor":"chrome";}

export function initWorkbench(options: WorkbenchOptions) {
  emit=options.emit;if(initialized)return;initialized=true;
  const root=$("workbench");
  document.addEventListener("click",handleClick);
  document.addEventListener("contextmenu",handleContextMenu);
  document.addEventListener("keydown",handleKeyDown,true);
  document.addEventListener("pointerdown",event=>{if(!$("wb-menu").contains(event.target as Node) && !(event.target as Element).closest("[data-menu]"))closeMenu(false);const target=event.target as HTMLElement;setFocus(focusContext(target));},true);
  document.addEventListener("focusin",event=>{const target=event.target as HTMLElement;setFocus(focusContext(target));});
  $("wb-search-input").addEventListener("input",event=>{searchDraft=(event.target as HTMLInputElement).value;});
  $("wb-search-form").addEventListener("submit",event=>{event.preventDefault();emit("search",{query:searchDraft});});
  $("wb-extension-search").addEventListener("input",event=>{extensionQuery=(event.target as HTMLInputElement).value;renderExtensions(true);});
  $("wb-evaluate-form").addEventListener("submit",event=>{event.preventDefault();const input=$("wb-evaluate-input") as HTMLInputElement;const expression=input.value.trim();if(expression){emit("evaluate",{expression});input.value="";}});
  $("wb-palette-input").addEventListener("input",event=>{paletteQuery=(event.target as HTMLInputElement).value;paletteIndex=0;renderPaletteResults();});
  $("wb-settings-content").addEventListener("change",handleSettingChange);
  $("wb-settings-content").addEventListener("focusout",()=>setTimeout(()=>renderModal(),0));
  installResize($("wb-sidebar-resizer"),"sidebar");installResize($("wb-panel-resizer"),"panel");installWindowDrag();
  window.addEventListener("resize",()=>{if(!$("wb-menu").hidden)closeMenu(false);});
  updateWorkbench({});
}

export function updateWorkbench(next: AnyRecord) {
  const previous=state;state={...state,...next};
  if(next.panel)state.panel={...(previous.panel || {}),...next.panel};
  if(next.settings)state.settings={...(previous.settings || {}),...next.settings};
  if(next.panel?.outputs)for(const [channel,text] of Object.entries(next.panel.outputs))receiveWorkbenchOutput({channel,text:String(text??"")});
  applyTheme();renderToolbar();renderTabs();renderBreadcrumbs();renderSidebar();renderPanel();renderStatus();renderPalette();renderModal();renderError();prepareMenuTriggers();
}
function applyTheme() {
  const theme=state.theme?.raw || state.theme || {},ui=theme.ui || {},editor=theme.editor || {};
  if(!changed("theme",theme))return;
  const values:Record<string,string>={"--wb-bg":ui["window.background"]||"#21252b","--wb-editor":editor.background||"#282c34","--wb-text":ui["text.primary"]||editor.foreground||"#abb2bf","--wb-muted":ui["text.secondary"]||"#8b929f","--wb-border":ui["border.subtle"]||"#343943","--wb-raised":ui["surface.elevated"]||"#2c313a","--wb-accent":ui.accent||"#61afef","--wb-error":ui["status.error"]||"#e06c75","--wb-success":ui["status.success"]||"#98c379","--wb-warning":ui["status.warning"]||"#e5c07b"};
  for(const [key,value]of Object.entries(values))document.documentElement.style.setProperty(key,value);
  document.documentElement.dataset.appearance=theme.appearance || "dark";
}
function renderToolbar() {
  const data=[state.workspace,state.tasks,state.selectedTask,state.taskRunning,state.debug?.state,state.launches,state.selectedLaunch];if(!changed("toolbar",data))return;
  const tasks=state.tasks || [],selected=tasks.find((x:any)=>x.id===state.selectedTask),running=!!state.taskRunning,debugState=state.debug?.state||"inactive";
  $("wb-project-button").innerHTML=`${icon("folder")}<span>${esc(state.workspace?.path?(state.workspace?.name||basename(state.workspace.path)):"Open Folder")}</span>${icon("down","wb-small-icon")}`;
  $("wb-project-button").title=state.workspace?.path || "Open Folder · ⌘⇧O";
  $("wb-task-button").innerHTML=`<span>${esc(selected?.label || "Select Build Target")}</span>${icon("down","wb-small-icon")}`;
  $("wb-task-button").hidden=!tasks.length;$("wb-task-button").title=selected?.label || "Select a build target";
  $("wb-build-button").innerHTML=`${icon(running?"stop":"build")}<span>${running?"Cancel":"Build"}</span>`;
  $("wb-build-button").setAttribute("aria-label",running?"Cancel running task":"Build selected target · ⌘B");
  ($("wb-build-button") as HTMLButtonElement).disabled=!running&&!state.selectedTask;
  $("wb-debug-button").innerHTML=`${icon(debugState==="stopped"?"play":debugState==="running"?"pause":"debug")}<span>${debugState==="stopped"?"Continue":debugState==="running"?"Pause":"Debug"}</span>`;$("wb-debug-button").dataset.action=debugState==="running"?"woody.debug.pause":"woody.debug.start";
  $("wb-debug-button").title=debugState==="stopped"?"Continue · F5":debugState==="running"?"Pause Debugging":"Start Debugging · F5";
}
function languageSymbol(language: string) {return ({c:"C",cpp:"C++",swift:"S",python:"Py",go:"Go",typescript:"TS",typescriptreact:"TSX",javascript:"JS",javascriptreact:"JSX",plaintext:""} as AnyRecord)[language] ?? "";}
function renderTabs() {
  const documents=state.documents || [];if(!changed("tabs",[documents,state.activeID]))return;
  const tabs=$("wb-document-tabs");tabs.innerHTML=documents.map((doc:any)=>`<div class="wb-document-tab ${doc.id===state.activeID||doc.active?"is-active":""}" role="tab" aria-selected="${!!(doc.id===state.activeID||doc.active)}" tabindex="0" data-document="${esc(doc.id)}" title="${esc(doc.path||doc.title)}"><span class="wb-file-language">${esc(languageSymbol(doc.language))||icon("file")}</span><span class="wb-tab-label">${esc(doc.title||basename(doc.path))}</span>${doc.readOnly?`<span class="wb-tab-readonly" title="Read-only">R</span>`:""}<button type="button" class="wb-tab-close ${doc.dirty?"is-dirty":""}" data-close-document="${esc(doc.id)}" aria-label="Close ${esc(doc.title)}" title="${doc.dirty?"Unsaved changes · ":""}Close">${doc.dirty?`<span class="wb-dirty-dot"></span>`:icon("close")}</button></div>`).join("");
  tabs.querySelector<HTMLElement>(".is-active")?.scrollIntoView({block:"nearest",inline:"nearest"});
  $("wb-welcome").hidden=documents.length>0;
}
function renderBreadcrumbs() {
  const doc=activeDocument(),debug=state.debug || {};if(!changed("breadcrumbs",[doc?.id,doc?.path,doc?.title,doc?.large,doc?.readOnly,debug.state]))return;
  let path=doc?.path || doc?.title || "",root=state.workspace?.path || "";if(root && path.startsWith(root+"/"))path=path.slice(root.length+1);
  $("wb-breadcrumb-path").innerHTML=doc ? `<span>${esc(state.workspace?.name||basename(root)||basename(doc.path?.split("/").slice(0,-1).join("/")))}</span>${icon("chevron")}<span class="wb-current-file">${esc(path)}</span>`:`<span>Workspace</span>`;
  $("wb-debug-controls").hidden=!["running","stopped","starting"].includes(debug.state);
  $("wb-debug-controls").innerHTML=`${button(debug.state==="stopped"?"Continue · F5":"Pause",debug.state==="stopped"?"play":"pause",debug.state==="stopped"?"woody.debug.start":"woody.debug.pause")}${button("Step Over · F10","step","woody.debug.next",debug.state!=="stopped"?"disabled":"")}${button("Step Into · F11","arrowDown","woody.debug.stepIn",debug.state!=="stopped"?"disabled":"")}${button("Step Out · ⇧F11","arrowUp","woody.debug.stepOut",debug.state!=="stopped"?"disabled":"")}${button("Stop Debugging · ⇧F5","stop","woody.debug.stop")}`;
  const banner=$("wb-range-banner");banner.hidden=!doc?.readOnly&&!doc?.large;banner.innerHTML=doc?.readOnly ? `${icon("info")}<span>Read-only preview · First 4 MiB</span><button data-action="woody.editor.openFull">Open Full File</button>`:`${icon("info")}<span>Large file · Lightweight editing</span>`;
}
function renderSidebar() {
  const id=currentSidebar(),visible=sidebarVisible();$("wb-sidebar").hidden=!visible;$("wb-sidebar-resizer").hidden=!visible;
  for(const button of document.querySelectorAll<HTMLElement>("[data-sidebar]")){const selected=button.dataset.sidebar===id&&visible;button.classList.toggle("is-active",selected);button.setAttribute("aria-pressed",String(selected));}
  $("wb-sidebar-title").textContent=({files:"Explorer",search:"Search",debug:"Run and Debug",extensions:"Extensions"}as AnyRecord)[id]||"Explorer";
  for(const page of document.querySelectorAll<HTMLElement>(".wb-sidebar-page"))page.hidden=page.id!==`wb-sidebar-${id}`;
  $("wb-sidebar-install").hidden=id!=="extensions";
  $("wb-sidebar-new-file").hidden=id!=="files";
  if(id==="files")renderFiles();else if(id==="search")renderSearch();else if(id==="debug")renderDebug();else if(id==="extensions")renderExtensions();
  renderESP();
}
function renderFiles() {
  const focusedFile=(document.activeElement as HTMLElement)?.closest<HTMLElement>("[data-file]")?.dataset.file;
  if(!changed("files",[state.files,state.workspace,activeDocument()?.path,Array.from(expandedDirectories)]))return;
  const root=state.workspace?.path?state.workspace:null;$("wb-tree-root").hidden=!root;$("wb-tree-root").innerHTML=`${icon("down")}<span>${esc(root?.name||basename(root?.path)||"")}</span>`;
  const rows:string[]=[];
  const walk=(files:any[],depth:number)=>{for(const file of files || []){const path=file.path||file.url||"",directory=!!file.directory,expanded=expandedDirectories.has(path)?expandedDirectories.get(path):!!file.expanded;
    rows.push(`<button type="button" role="treeitem" aria-level="${depth+1}" ${directory?`aria-expanded="${expanded}"`:""} class="wb-tree-row ${activeDocument()?.path===path?"is-active":""}" style="--depth:${depth}" data-file="${esc(path)}" data-directory="${directory}" title="${esc(path)}"><span class="wb-tree-arrow">${directory?icon(expanded?"down":"chevron"):""}</span><span class="wb-tree-file-icon ${directory?"":"wb-file-language"}">${directory?icon("folder"):esc(languageSymbol(file.language||languageForFile(path)))||icon("file")}</span><span class="wb-tree-label">${esc(file.name||basename(path))}</span></button>`);
    if(directory&&expanded){if(Array.isArray(file.children))walk(file.children,depth+1);else rows.push(`<div class="wb-tree-loading" style="--depth:${depth+1}">Loading…</div>`);}
  }};walk(state.files || [],0);
  $("wb-file-tree").innerHTML=rows.join("") || `<div class="wb-sidebar-empty">${root?"No files in this folder.":"Open a folder to browse files."}${!root?'<button class="wb-text-button" data-action="woody.workspace.open">Open Folder…</button>':""}</div>`;
  if(focusedFile)Array.from($("wb-file-tree").querySelectorAll<HTMLElement>("[data-file]")).find(row=>row.dataset.file===focusedFile)?.focus();
}
function languageForFile(path:string) {const extension=path.split(".").pop()?.toLowerCase();return ({c:"c",cpp:"cpp",hpp:"cpp",h:"cpp",swift:"swift",py:"python",go:"go",ts:"typescript",tsx:"typescriptreact",js:"javascript"}as AnyRecord)[extension||""]||"plaintext";}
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
  $("wb-debug-state").textContent=({inactive:"Ready",starting:"Starting…",running:"Running",stopped:"Paused",terminating:"Stopping…",failed:"Failed"}as AnyRecord)[debug.state]||"Ready";
  $("wb-debug-start").innerHTML=`${icon(debug.state==="stopped"?"play":"debug")}<span>${debug.state==="stopped"?"Continue":"Start Debugging"}</span>`;
  $("wb-debug-stop").hidden=["inactive","failed",undefined].includes(debug.state);
  const frames=debug.frames || debug.stackFrames || [];
  $("wb-debug-frames").innerHTML=frames.map((frame:any)=>`<button class="wb-frame ${debug.selectedFrame===frame.id?"is-active":""}" data-frame="${Number(frame.id)}"><span>${esc(frame.name)}</span><small>${esc(basename(frame.path||""))}${frame.line?`:${frame.line}`:""}</small></button>`).join("") || `<p class="wb-help">${debug.state==="running"?"Pause to inspect the call stack.":"Add a breakpoint, then start debugging."}</p>`;
  const scopes=debug.scopes || [],selectedScope=scopes.find((s:any)=>(s.variablesReference||s.reference)===debug.selectedScope) || scopes.find((s:any)=>!s.expensive) || scopes[0];
  $("wb-debug-scope").hidden=scopes.length<2;$("wb-debug-scope").innerHTML=`<span>${esc(selectedScope?.name||"Locals")}</span>${icon("down")}`;
  const variableRows:string[]=[];
  const variable=(item:any,depth=0)=>{const reference=Number(item.variablesReference||item.reference||0),expanded=expandedVariables.has(reference),children=item.children || debug.variableChildren?.[reference] || debug.children?.[reference];variableRows.push(`<div class="wb-variable" style="--depth:${depth}"><button class="wb-variable-row" ${reference>0?`data-variable="${reference}"`:"disabled"} title="${esc(item.type||item.name)}"><span class="wb-variable-arrow">${reference>0?icon(expanded?"down":"chevron"):""}</span><span class="wb-variable-name">${esc(item.name)}</span><span class="wb-variable-value">${esc(item.value)}</span></button></div>`);if(expanded&&Array.isArray(children))children.forEach((x:any)=>variable(x,depth+1));};
  (debug.variables || []).forEach((x:any)=>variable(x));$("wb-debug-variables").innerHTML=variableRows.join("") || `<p class="wb-help">Variables appear when paused.</p>`;
  const breakpoints:any[]=[];if(Array.isArray(debug.breakpoints))breakpoints.push(...debug.breakpoints);else for(const [path,lines]of Object.entries(debug.breakpoints || {}))for(const line of lines as any[])breakpoints.push(typeof line==="object"?{path,...line}:{path,line});
  $("wb-breakpoint-count").textContent=breakpoints.length?String(breakpoints.length):"";
  $("wb-debug-breakpoints").innerHTML=breakpoints.map((bp:any)=>`<div class="wb-breakpoint-row">${icon("dot","wb-breakpoint-dot")}<button data-open-path="${esc(bp.path)}" data-line="${Number(bp.line)}">${esc(basename(bp.path))}<span>:${Number(bp.line)}</span></button><button class="wb-icon-button" data-remove-breakpoint="${esc(bp.path)}" data-line="${Number(bp.line)}" title="Remove breakpoint" aria-label="Remove breakpoint">${icon("close")}</button></div>`).join("") || `<p class="wb-help">Click beside a line number to add one.</p>`;
}
function renderExtensions(force=false) {
  if(!force&&!changed("extensions",[state.extensions,extensionQuery]))return;
  const query=extensionQuery.toLowerCase(),extensions=(state.extensions || []).filter((item:any)=>!query||`${item.name} ${item.id} ${item.runtime}`.toLowerCase().includes(query));
  $("wb-extension-list").innerHTML=extensions.map((item:any)=>`<article class="wb-extension" data-extension="${esc(item.id)}"><div class="wb-extension-title">${icon(item.runtime==="declarative"?"settings":"extensions")}<strong>${esc(item.name||item.id)}</strong><button class="wb-icon-button" data-extension-menu="${esc(item.id)}" data-menu title="Extension actions" aria-label="Extension actions">${icon("more")}</button></div><div class="wb-extension-description">${esc(item.description||item.id)}</div><div class="wb-extension-meta"><span>${esc(item.runtime==="declarative"?"Theme":item.runtime==="quickjs"?"QuickJS":"Go")} · ${esc(item.version||"")}</span><span class="wb-extension-state ${item.state==="failed"?"is-error":""}">${esc(item.enabled===false?"Disabled":item.state==="declarative"?"Loaded":item.state==="active"?"Active":item.state==="failed"?"Failed":"Ready")}</span><button class="wb-mini-button" data-extension-toggle="${esc(item.id)}" data-enabled="${item.enabled!==false}">${item.enabled===false?"Enable":"Disable"}</button></div>${(item.lastError||item.error)?`<p class="wb-inline-error">${esc(item.lastError||item.error)}</p>`:""}</article>`).join("") || `<div class="wb-sidebar-empty">${extensionQuery?"No matching extensions.":"No extensions installed."}</div>`;
}
function renderESP() {
  const serial=state.serial || {},enabled=!!serial.enabled;$("wb-esp-context").hidden=!enabled || !["files","debug"].includes(currentSidebar());if(!enabled||!changed("esp",serial))return;
  $("wb-esp-context").innerHTML=`<div class="wb-section-header"><span>${icon("serial")} ESP-IDF</span>${button("Refresh serial ports","refresh","esp.refresh")}</div><button class="wb-field-select" data-menu="sdk" title="${esc(serial.sdk||"Select SDK")}">${icon("folder")}<span>${esc(basename(serial.sdk)||"Select SDK…")}</span>${icon("down")}</button><div class="wb-esp-target"><button class="wb-field-select" data-menu="chip"><span>${esc(serial.chip||"Select chip")}</span>${icon("down")}</button><button class="wb-mini-button" data-action="esp.setTarget">Set</button></div><button class="wb-field-select" data-menu="serial-port"><span>${esc(basename(serial.selectedDevice)||"Select serial port")}</span>${icon("down")}</button><label class="wb-compact-label">OpenOCD board<input class="wb-text-input" data-board-input value="${esc(serial.board||"")}" placeholder="board/esp32s3-builtin.cfg"></label><div class="wb-button-row"><button class="wb-button" data-action="woody.esp.flash">${icon("arrowDown")}Flash</button><button class="wb-button" data-action="woody.esp.monitor">${icon("serial")}Monitor</button></div>`;
  $("wb-esp-context").querySelector<HTMLInputElement>("[data-board-input]")?.addEventListener("change",e=>emit("setBoard",{value:(e.target as HTMLInputElement).value}));
}
function panelTabs() {const tabs=["Problems","Build","Debug Console","Terminal"];if(state.serial?.enabled)tabs.push("Serial");const extra=(state.panel?.channels || []).filter((x:string)=>!tabs.includes(x)&&x!=="Serial");if(extra.length)tabs.push("Output");return tabs;}
function renderPanel() {
  const panel=state.panel || {},visible=!!panel.visible,tab=currentTab();$("wb-bottom-panel").hidden=!visible;$("wb-panel-resizer").hidden=!visible;
  const isSerial=tab==="Serial"&&!!state.serial?.enabled,isTerminal=tab==="Terminal",isProblems=tab==="Problems";
  $("wb-terminal-container").hidden=!isTerminal;$("wb-serial-container").hidden=!isSerial;$("wb-problems-container").hidden=!isProblems;$("wb-output-container").hidden=isTerminal||isSerial||isProblems;
  $("wb-evaluate-form").hidden=tab!=="Debug Console";$("wb-clear-output").hidden=isTerminal||isSerial||isProblems;$("wb-new-terminal").hidden=!isTerminal;
  const tabs=panelTabs(),standard=tabs.includes(tab),selected=standard?tab:"Output";
  if(changed("panel-tabs",[tabs,selected,(state.problems||[]).length]))$("wb-panel-tabs").innerHTML=tabs.map(name=>`<button class="wb-panel-tab ${name===selected?"is-active":""}" role="tab" aria-selected="${name===selected}" data-panel-tab="${esc(name)}" ${name==="Serial"?'title="ESP-IDF serial monitor · device connection required"':""}>${esc(name==="Serial"?"Serial Monitor":name)}${name==="Problems"&&(state.problems||[]).length?`<span class="wb-count">${state.problems.length}</span>`:""}</button>`).join("");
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
function renderStatus() {
  const status=state.status || {},doc=activeDocument(),problems=state.problems || [],debugState=state.debug?.state;
  if(!changed("status",[status,problems.length,doc?.encoding,doc?.lineEnding,state.taskRunning,state.taskState,debugState,state.settings?.values?.["appearance.theme"]]))return;
  $("wb-statusbar").classList.toggle("is-debugging",["running","stopped"].includes(debugState));
  $("wb-status-language").innerHTML=`<span class="wb-status-dot ${/missing|not installed|failed/i.test(status.service||"")?"is-warning":""}"></span>${esc(status.language==="plaintext"?"Plain Text":status.language||"Plain Text")}`;$("wb-status-language").title=status.service||"Language Tools";
  $("wb-status-problems").innerHTML=`${icon(problems.length?"warning":"check")}<span>${problems.length?`${problems.length} problems`:"No problems"}</span>`;
  $("wb-status-task").textContent=state.taskRunning?state.taskState||"Working…":"";
  $("wb-status-detail").textContent=status.detail||"";$("wb-status-cursor").textContent=status.cursor||"Ln 1, Col 1";$("wb-status-encoding").textContent=doc?.encoding||"UTF-8";$("wb-status-ending").textContent=doc?.lineEnding||"LF";
  $("wb-status-theme").textContent=state.settings?.themes?.find((t:any)=>t.id===state.settings?.values?.["appearance.theme"])?.name||state.theme?.name||"One Dark Pro";
}

function handleClick(event: MouseEvent) {
  const target=event.target as HTMLElement;
  if(target.closest("#wb-file-name-backdrop"))return;
  const actionButton=target.closest<HTMLElement>("[data-action]");
  if(actionButton){const action=actionButton.dataset.action!;if((actionButton as HTMLButtonElement).disabled)return;
    const local:Record<string,()=>void>={"build.primary":()=>command(state.taskRunning?"woody.task.cancel":"woody.build"),"panel.close":()=>{setPanel(currentTab(),false);focusEditor();},"output.clear":()=>{const channel=currentTab();receiveWorkbenchOutput({channel,text:""});emit("clearOutput",{channel});},"output.revealLogs":()=>emit("revealLogs",{}),"terminal.new":()=>{setPanel("Terminal");emit("terminal.select",{session:"shell"});},"esp.refresh":()=>emit("refreshSerialPorts",{}),"esp.setTarget":()=>emit("setESPTarget",{}),"palette.close":()=>closePalette(),"settings.close":()=>closeSettings(),"tools.close":()=>emit("closeTools",{}),"error.dismiss":()=>emit("dismissError",{}),"keybindings.apply":()=>saveKeybindings(false),"keybindings.open":()=>saveKeybindings(true),"settings.openJSON":()=>emit("openSettingsJSON",{}),"theme.create":()=>emit("createTheme",{}),"theme.edit":()=>emit("editTheme",{})};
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
  const settingsTabButton=target.closest<HTMLElement>("[data-settings-tab]");if(settingsTabButton){settingsTab=settingsTabButton.dataset.settingsTab!;renderModal(true);return;}
  const tool=target.closest<HTMLElement>("[data-tool-install]");if(tool){emit("tool.install",{kind:tool.dataset.toolInstall});return;}
  const debuggerInstaller=target.closest<HTMLElement>("[data-debugger-install]");if(debuggerInstaller){emit("debugger.install",{kind:debuggerInstaller.dataset.debuggerInstall});return;}
  const chooseTool=target.closest<HTMLElement>("[data-tool-choose]");if(chooseTool){emit("tool.choose",{kind:chooseTool.dataset.toolChoose});return;}
  const browse=target.closest<HTMLElement>("[data-settings-browse]");if(browse){emit("settingsPath",{key:browse.dataset.settingsBrowse,directory:browse.dataset.directory==="true"});return;}
  const paletteItem=target.closest<HTMLElement>("[data-palette-index]");if(paletteItem){paletteIndex=Number(paletteItem.dataset.paletteIndex);choosePaletteItem();return;}
  const menu=target.closest<HTMLElement>("[data-menu]");if(menu){event.stopPropagation();openNamedMenu(menu,menu.dataset.menu||"");return;}
  if(target.id==="wb-palette-backdrop")closePalette();
  if(target.id==="wb-settings-backdrop")closeSettings();
  if(target.id==="wb-tools-backdrop")emit("closeTools",{});
  if(target.id==="wb-error-backdrop")emit("dismissError",{});
}
function openNamedMenu(anchor: HTMLElement, name: string) {
  if(!$("wb-menu").hidden&&menuAnchor===anchor){closeMenu();return;}
  if(name==="project")showMenu(anchor,[{label:"Open Folder…",icon:"folder",shortcut:"⌘⇧O",action:()=>command("woody.workspace.open")},{label:"Open File…",icon:"file",shortcut:"⌘O",action:()=>command("woody.file.open")},{separator:true},{label:"Reveal Workspace in Finder",icon:"external",disabled:!state.workspace?.path,action:()=>emit("fileAction",{op:"reveal",path:state.workspace?.path})}]);
  else if(name==="tasks")showMenu(anchor,(state.tasks||[]).map((task:any)=>({label:task.label,selected:task.id===state.selectedTask,action:()=>emit("selectTask",{id:task.id})})));
  else if(name==="run")showMenu(anchor,[{label:"Build and Run",icon:"play",action:()=>command("woody.run")},{label:"Start Debugging",icon:"debug",shortcut:"F5",action:()=>command("woody.debug.start")},{separator:true},...(state.launches||[]).map((launch:any)=>({label:launch.name,selected:launch.id===state.selectedLaunch,action:()=>{emit("selectLaunch",{id:launch.id});command("woody.debug.start");}})),{separator:true},{label:"Edit Debug Configurations…",action:()=>command("woody.workspace.launch")},{label:"Edit Build Tasks…",action:()=>command("woody.workspace.tasks")}]);
  else if(name==="launch")showMenu(anchor,[{label:"Automatic Configuration",selected:!state.selectedLaunch,action:()=>emit("selectLaunch",{id:""})},...(state.launches||[]).map((launch:any)=>({label:launch.name,selected:launch.id===state.selectedLaunch,action:()=>emit("selectLaunch",{id:launch.id})})),{separator:true},{label:"Edit launch.json…",action:()=>command("woody.workspace.launch")}]);
  else if(name==="scope")showMenu(anchor,(state.debug?.scopes||[]).map((scope:any)=>({label:scope.name,selected:(scope.variablesReference||scope.reference)===state.debug?.selectedScope,action:()=>emit("selectScope",{reference:scope.variablesReference||scope.reference})})));
  else if(name==="sidebar")showMenu(anchor,[{label:"New File",icon:"file",shortcut:"⌘N",action:()=>command("woody.file.new")},{label:"Open Folder…",icon:"folder",action:()=>command("woody.workspace.open")},{label:"Refresh",icon:"refresh",action:()=>emit("refreshWorkspace",{})},{separator:true},{label:"Hide Sidebar",action:()=>{state.sidebarVisible=false;emit("setSidebar",{id:currentSidebar(),visible:false});renderSidebar();notifyLayout();}}]);
  else if(name==="output")openOutputMenu(anchor);
  else if(name==="serial-port")showMenu(anchor,[{label:"Choose serial port",selected:!state.serial?.selectedDevice,action:()=>emit("selectDevice",{path:""})},...(state.serial?.ports||[]).map((port:any)=>{const path=typeof port==="string"?port:port.path;return{label:basename(path),detail:path,selected:path===state.serial?.selectedDevice,action:()=>emit("selectDevice",{path})};}),{separator:true},{label:"Refresh Ports",icon:"refresh",action:()=>emit("refreshSerialPorts",{})}]);
  else if(name==="chip")showMenu(anchor,(state.serial?.targets||[]).map((chip:any)=>({label:typeof chip==="string"?chip:chip.id,selected:chip===state.serial?.chip,action:()=>emit("selectChip",{id:typeof chip==="string"?chip:chip.id})})));
  else if(name==="sdk")showMenu(anchor,[{label:"Select ESP-IDF SDK…",icon:"folder",action:()=>command("woody.esp.configure")},{label:"Menuconfig",icon:"settings",action:()=>command("woody.esp.menuconfig")}]);
  else if(name==="theme")showMenu(anchor,(state.settings?.themes||[]).map((theme:any)=>({label:theme.name,selected:theme.id===state.settings?.values?.["appearance.theme"],action:()=>emit("setting",{key:"appearance.theme",value:theme.id})})));
  else if(name==="autosave")showMenu(anchor,[{label:"Off",selected:state.settings?.values?.["files.autoSave"]!=="afterDelay",action:()=>emit("setting",{key:"files.autoSave",value:"off"})},{label:"After one second",selected:state.settings?.values?.["files.autoSave"]==="afterDelay",action:()=>emit("setting",{key:"files.autoSave",value:"afterDelay"})}]);
  else if(name==="bindingsScope")showMenu(anchor,[{label:"User",selected:keybindingsScope==="user",action:()=>{keybindingsScope="user";renderModal(true);}},{label:"Workspace",selected:keybindingsScope==="workspace",disabled:!state.workspace,action:()=>{keybindingsScope="workspace";renderModal(true);}}]);
}
function openOutputMenu(anchor:HTMLElement) {const channels=(state.panel?.channels||["Extensions","Language Services"]).filter((name:string)=>!["Build","Debug Console","Problems","Terminal","Serial"].includes(name));showMenu(anchor,channels.length?channels.map((channel:string)=>({label:channel,selected:channel===currentTab(),action:()=>setPanel(channel)})):[{label:"No additional output channels",disabled:true}]);}
function openExtensionMenu(anchor:HTMLElement,id:string) {
  const extension=(state.extensions||[]).find((item:any)=>item.id===id);if(!extension)return;
  const commands=extension.commands || (state.commands||[]).filter((x:any)=>x.id?.startsWith(id+"."));
  showMenu(anchor,[...commands.map((item:any)=>({label:item.title||item.id,icon:"play",action:()=>command(item.id)})),...(commands.length?[{separator:true}]:[]),{label:extension.enabled===false?"Enable":"Disable",action:()=>emit("extension",{op:extension.enabled===false?"enable":"disable",id})},{label:"Show Extension Output",action:()=>setPanel("Extensions")},{label:"Reveal in Finder",icon:"external",action:()=>emit("extension",{op:"reveal",id})},...(extension.state==="failed"?[{label:"Retry Activation",icon:"refresh",action:()=>emit("extension",{op:"activate",id})}]:[]),...(extension.canUninstall||extension.userInstalled?[{separator:true},{label:"Uninstall…",icon:"trash",action:()=>emit("extension",{op:"uninstall",id})}]:[])]);
}
function handleContextMenu(event:MouseEvent) {
  if(event.defaultPrevented)return;
  const target=event.target as HTMLElement;
  if(target.closest(".cm-editor,.cm-tooltip,.woody-hover,.xterm,#terminal-host,#serial-terminal-host"))return;
  const tab=target.closest<HTMLElement>("[data-document]");
  if(tab){event.preventDefault();const id=tab.dataset.document!,doc=(state.documents||[]).find((d:any)=>d.id===id);showMenu(tab,[{label:"Save",shortcut:"⌘S",action:()=>emit("documentAction",{op:"save",id})},{label:"Save As…",shortcut:"⌘⇧S",action:()=>emit("documentAction",{op:"saveAs",id})},{separator:true},{label:"Reveal in Finder",icon:"external",disabled:!doc?.path,action:()=>emit("documentAction",{op:"reveal",id})},{label:"Copy Path",icon:"copy",disabled:!doc?.path,action:()=>emit("documentAction",{op:"copyPath",id})},{separator:true},{label:"Close",shortcut:"⌘W",action:()=>emit("closeDocument",{id})},{label:"Close Other Tabs",disabled:(state.documents||[]).length<2,action:()=>emit("documentAction",{op:"closeOthers",id})},{label:"Close All Tabs",action:()=>emit("documentAction",{op:"closeAll",id})}],event);return;}
  const file=target.closest<HTMLElement>("[data-file]");
  if(file){event.preventDefault();const path=file.dataset.file!,directory=file.dataset.directory==="true";showMenu(file,[...(!directory?[{label:"Open",icon:"file",action:()=>emit("openFile",{path})},{label:"Open to the Side",icon:"split",action:()=>emit("fileAction",{op:"openToSide",path})},{separator:true}]:[{label:"New File…",icon:"plus",action:()=>promptFileName("newFile",path)},{label:"New Folder…",icon:"folder",action:()=>promptFileName("newFolder",path)},{separator:true}]),{label:"Reveal in Finder",icon:"external",action:()=>emit("fileAction",{op:"reveal",path})},{label:"Copy Path",icon:"copy",action:()=>emit("fileAction",{op:"copyPath",path})},{separator:true},{label:"Rename…",action:()=>promptFileName("rename",path)}],event);return;}
  const extension=target.closest<HTMLElement>("[data-extension]");if(extension){event.preventDefault();openExtensionMenu(extension,extension.dataset.extension!);return;}
  if(target.closest("#wb-output-container")){event.preventDefault();const selectedText=window.getSelection()?.toString()||"";showMenu($("wb-output-container"),[{label:"Copy Selection",icon:"copy",disabled:!selectedText,action:()=>emit("copyText",{text:selectedText})},{label:"Select All",shortcut:"⌘A",action:()=>{const range=document.createRange();range.selectNodeContents($("wb-output-text"));window.getSelection()?.removeAllRanges();window.getSelection()?.addRange(range);}},{separator:true},{label:"Clear Display",icon:"trash",action:()=>{receiveWorkbenchOutput({channel:currentTab(),text:""});emit("clearOutput",{channel:currentTab()});paintOutput();}},{label:"Reveal Saved Logs",icon:"folder",action:()=>emit("revealLogs",{})}],event);}
}
function showMenu(anchor:HTMLElement,items:MenuItem[],point?:MouseEvent) {
  closeMenu(false);menuAnchor=anchor;anchor.setAttribute("aria-haspopup","menu");anchor.setAttribute("aria-expanded","true");restoreFocus=document.activeElement as HTMLElement;
  const menu=$("wb-menu");menu.replaceChildren();menu.hidden=false;
  let count=0;
  for(const item of items){if(item.separator){if(count && menu.lastElementChild?.tagName!=="HR")menu.append(document.createElement("hr"));continue;}count++;const row=document.createElement("button");row.type="button";row.role="menuitem";row.disabled=!!item.disabled;row.className="wb-menu-item";row.innerHTML=`<span class="wb-menu-icon">${item.selected?icon("check"):item.icon?icon(item.icon):""}</span><span class="wb-menu-label">${esc(item.label)}${item.detail?`<small>${esc(item.detail)}</small>`:""}</span>${item.shortcut?`<kbd>${esc(item.shortcut)}</kbd>`:""}`;row.onclick=()=>{closeMenu(false);item.action?.();};menu.append(row);}
  while(menu.lastElementChild?.tagName==="HR")menu.lastElementChild.remove();
  if(!count){const empty=document.createElement("span");empty.className="wb-menu-empty";empty.textContent="No options available";menu.append(empty);}
  const bounds=anchor.getBoundingClientRect();menu.style.left="0px";menu.style.top="0px";
  const width=menu.offsetWidth,height=menu.offsetHeight,x=point?.clientX??bounds.left,y=point?.clientY??bounds.bottom+4;
  menu.style.left=`${Math.max(6,Math.min(x,window.innerWidth-width-6))}px`;menu.style.top=`${Math.max(6,Math.min(y,window.innerHeight-height-6))}px`;
  menu.querySelector<HTMLButtonElement>("button:not(:disabled)")?.focus();
}
function closeMenu(restore=true){if(!initialized)return;const wasOpen=!$("wb-menu").hidden;$("wb-menu").hidden=true;menuAnchor?.setAttribute("aria-expanded","false");menuAnchor=null;if(wasOpen&&restore&&restoreFocus?.isConnected)restoreFocus.focus();}
function handleKeyDown(event:KeyboardEvent) {
  if(document.getElementById("wb-file-name-backdrop"))return;
  const menuTrigger=(event.target as HTMLElement).closest<HTMLElement>("[data-menu]");
  if($("wb-menu").hidden&&menuTrigger&&["ArrowDown","Enter"," "].includes(event.key)){event.preventDefault();event.stopPropagation();if(menuTrigger.dataset.extensionMenu)openExtensionMenu(menuTrigger,menuTrigger.dataset.extensionMenu);else openNamedMenu(menuTrigger,menuTrigger.dataset.menu||"");return;}
  if(!$("wb-menu").hidden){const items=Array.from($("wb-menu").querySelectorAll<HTMLButtonElement>("button:not(:disabled)")),index=items.indexOf(document.activeElement as HTMLButtonElement);if(event.key==="Escape"){event.preventDefault();event.stopPropagation();closeMenu();}else if(event.key==="ArrowDown"||event.key==="ArrowUp"){event.preventDefault();event.stopPropagation();items[(index+(event.key==="ArrowDown"?1:-1)+items.length)%items.length]?.focus();}else if(event.key==="Tab"){closeMenu(false);}return;}
  if(state.paletteVisible){if(event.key==="Escape"){event.preventDefault();event.stopPropagation();closePalette();}else if(event.key==="ArrowDown"||event.key==="ArrowUp"){event.preventDefault();event.stopPropagation();paletteIndex=Math.max(0,Math.min(paletteItems().length-1,paletteIndex+(event.key==="ArrowDown"?1:-1)));renderPaletteResults();}else if(event.key==="Enter"){event.preventDefault();event.stopPropagation();choosePaletteItem();}trapFocus(event,$("wb-palette"));return;}
  const modal=state.settingsVisible?$("wb-settings-dialog"):state.languageToolsVisible?$("wb-tools-dialog"):state.errorMessage?$("wb-error-dialog"):null;
  if(modal){if(event.key==="Escape"){event.preventDefault();event.stopPropagation();if(state.errorMessage)emit("dismissError",{});else if(state.languageToolsVisible)emit("closeTools",{});else closeSettings();}trapFocus(event,modal);return;}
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
  const tab=(event.target as HTMLElement).closest<HTMLElement>("[data-document]");if(tab&&(event.key==="Enter"||event.key===" ")){event.preventDefault();emit("activateDocument",{id:tab.dataset.document});}
  if((event.metaKey||event.ctrlKey)&&event.key.toLowerCase()==="a"&&(event.target as HTMLElement).closest("#wb-output-container")){event.preventDefault();const range=document.createRange();range.selectNodeContents($("wb-output-text"));window.getSelection()?.removeAllRanges();window.getSelection()?.addRange(range);}
}
function trapFocus(event:KeyboardEvent,container:HTMLElement){if(event.key!=="Tab")return;const nodes=Array.from(container.querySelectorAll<HTMLElement>('button:not(:disabled), input:not(:disabled), textarea:not(:disabled), [tabindex="0"]')).filter(x=>x.offsetParent!==null),first=nodes[0],last=nodes[nodes.length-1];if(event.shiftKey&&document.activeElement===first){event.preventDefault();last?.focus();}else if(!event.shiftKey&&document.activeElement===last){event.preventDefault();first?.focus();}}
function paletteItems(){const query=paletteQuery.trim().toLowerCase();if(state.quickOpen)return(state.fileIndex||[]).map((x:any)=>typeof x==="string"?{path:x,name:basename(x)}:x).filter((file:any)=>!query||String(file.path||file.name).toLowerCase().includes(query)).slice(0,80);return(state.commands||[]).filter((item:any)=>!query||`${item.category||""} ${item.title||item.id}`.toLowerCase().includes(query)).slice(0,80);}
function renderPalette(){const visible=!!state.paletteVisible,wasHidden=$("wb-palette-backdrop").hidden;$("wb-palette-backdrop").hidden=!visible;if(!visible)return;if(wasHidden){paletteQuery="";paletteIndex=0;const input=$("wb-palette-input") as HTMLInputElement;input.value="";input.placeholder=state.quickOpen?"Search files by name…":"Type a command…";$("wb-palette-kind").innerHTML=icon(state.quickOpen?"search":"command");requestAnimationFrame(()=>input.focus());}if(changed("palette",[state.quickOpen,state.fileIndex,state.commands,paletteQuery,paletteIndex,visible]))renderPaletteResults();}
function renderPaletteResults(){const items=paletteItems();paletteIndex=Math.max(0,Math.min(paletteIndex,items.length-1));$("wb-palette-results").innerHTML=items.map((item:any,index:number)=>`<button class="wb-palette-item ${index===paletteIndex?"is-selected":""}" data-palette-index="${index}" role="option" aria-selected="${index===paletteIndex}">${state.quickOpen?icon("file"):""}<span>${!state.quickOpen&&item.category?`<small>${esc(item.category)}:</small> `:""}${esc(state.quickOpen?item.name||basename(item.path):item.title||item.id)}</span><small>${esc(state.quickOpen?String(item.path).replace((state.workspace?.path||"")+"/",""):item.shortcut||"")}</small></button>`).join("")||'<div class="wb-palette-empty">No matching results</div>';$("wb-palette-count").textContent=state.quickOpen?"Files in workspace":`${items.length} commands`;$("wb-palette-results").querySelector(".is-selected")?.scrollIntoView({block:"nearest"});}
function choosePaletteItem(){const item=paletteItems()[paletteIndex];if(!item)return;if(state.quickOpen)emit("openFile",{path:item.path});else command(item.id);closePalette();}
function closePalette(){state.paletteVisible=false;$("wb-palette-backdrop").hidden=true;emit("closePalette",{});focusEditor();}
function closeSettings(){state.settingsVisible=false;$("wb-settings-backdrop").hidden=true;emit("closeSettings",{});focusEditor();}

function settingInput(key:string,label:string,placeholder="",type="text",bounds?:[number,number]) {const value=state.settings?.values?.[key]??"";return `<label class="wb-setting-row"><span>${esc(label)}</span><input class="wb-text-input ${type==="number"?"wb-number-input":""}" type="${type}" data-setting="${esc(key)}" value="${esc(value)}" placeholder="${esc(placeholder)}" ${bounds?`min="${bounds[0]}" max="${bounds[1]}" step="1"`:""}></label>`;}
function settingToggle(key:string,label:string,detail:string) {return `<label class="wb-toggle-row"><span><strong>${esc(label)}</strong><small>${esc(detail)}</small></span><input type="checkbox" role="switch" class="wb-switch" data-setting="${esc(key)}" ${state.settings?.values?.[key]?"checked":""}></label>`;}
const bindingDrafts=new Map<string,string>();
function renderModal(force=false) {
  const settings=!!state.settingsVisible,tools=!!state.languageToolsVisible;
  const wasSettingsHidden=$("wb-settings-backdrop").hidden,wasToolsHidden=$("wb-tools-backdrop").hidden;
  $("wb-settings-backdrop").hidden=!settings;$("wb-tools-backdrop").hidden=!tools;
  if(settings){
    const data=[settingsTab,state.settings,keybindingsScope,state.tools];
    const content=$("wb-settings-content"),focused=content.contains(document.activeElement)&&!!(document.activeElement as HTMLElement)?.matches("input,textarea");
    if(force||(!focused&&changed("settings",data))||wasSettingsHidden){
      if(focused&&!force&&!wasSettingsHidden)return;
      rendered.set("settings",JSON.stringify(data));
      $("wb-settings-tabs").innerHTML=[["editor","Editor","file"],["appearance","Appearance","settings"],["keybindings","Keybindings","keyboard"],["tools","Tools","tools"]].map(([id,label,ic])=>`<button class="${settingsTab===id?"is-active":""}" data-settings-tab="${id}">${icon(ic)}${label}</button>`).join("");
      const values=state.settings?.values||{};
      if(settingsTab==="editor")content.innerHTML=`<section class="wb-settings-section"><h3>Text and layout</h3>${settingInput("editor.fontFamily","Font family","SFMono-Regular, Menlo, monospace") }<div class="wb-setting-columns">${settingInput("editor.fontSize","Font size (px)","14","number",[8,48])}${settingInput("editor.lineHeight","Line height (px)","22","number",[10,96])}</div>${settingToggle("editor.lineWrapping","Wrap long lines","Keep long lines within the editor width.")}</section><section class="wb-settings-section"><h3>Indentation</h3>${settingInput("editor.tabSize","Tab width","4","number",[1,16])}${settingToggle("editor.indentWithTabs","Indent with tabs","Use tabs instead of spaces for indentation.")}</section><section class="wb-settings-section"><h3>Files</h3><div class="wb-setting-row"><span>Auto-save</span><button class="wb-field-select" data-menu="autosave"><span>${values["files.autoSave"]==="afterDelay"?"After one second":"Off"}</span>${icon("down")}</button></div><p class="wb-help">Auto-save applies to files that already have a location.</p></section>`;
      else if(settingsTab==="appearance")content.innerHTML=`<section class="wb-settings-section"><h3>Color theme</h3><button class="wb-field-select" data-menu="theme"><span>${esc(state.settings?.themes?.find((t:any)=>t.id===values["appearance.theme"])?.name||"One Dark Pro")}</span>${icon("down")}</button><div class="wb-button-row wb-settings-actions"><button class="wb-button" data-action="woody.theme.import">Import Theme…</button><button class="wb-button" data-action="theme.create">Create from Current…</button><button class="wb-text-button" data-action="theme.edit">Edit Theme JSON</button></div></section><section class="wb-settings-section"><h3>Preview</h3><div class="wb-theme-preview"><code><span style="color:${esc(state.theme?.syntax?.keyword||"#c678dd")}">const</span> <span style="color:${esc(state.theme?.syntax?.variable||"#e06c75")}">message</span> = <span style="color:${esc(state.theme?.syntax?.string||"#98c379")}">"Hello, Woody"</span>;</code><div class="wb-theme-swatches">${["keyword","function","string","number","type","comment"].map(token=>`<span><i style="background:${esc(state.theme?.syntax?.[token]||"#abb2bf")}"></i>${token}</span>`).join("")}</div></div><p class="wb-help">The same theme tokens style the workspace and editor. Theme changes preserve documents and undo.</p></section>`;
      else if(settingsTab==="keybindings"){
        const bindings=state.settings?.keybindings || {},draft=bindingDrafts.get(keybindingsScope)??bindings[keybindingsScope]??'{\n  "version": "1",\n  "bindings": []\n}';
        const records=bindings.records || [],counts=new Map<string,number>();records.forEach((r:any)=>counts.set(r.key,(counts.get(r.key)||0)+1));
        content.innerHTML=`<section class="wb-settings-section"><div class="wb-keybindings-heading"><h3>Keyboard shortcuts</h3><button class="wb-field-select" data-menu="bindingsScope"><span>${keybindingsScope==="user"?"User":"Workspace"}</span>${icon("down")}</button></div><p class="wb-help">User → workspace → extension → default. Conditions determine which binding applies.</p><textarea id="wb-keybindings-editor" class="wb-json-editor" spellcheck="false" aria-label="Keybindings JSON">${esc(draft)}</textarea><div class="wb-button-row"><button class="wb-button wb-primary" data-action="keybindings.apply">Apply</button><button class="wb-button" data-action="keybindings.open">Apply and Open in Editor</button><span id="wb-keybindings-message" class="wb-help" role="status"></span></div></section><section class="wb-settings-section"><h3>Binding sources</h3><div class="wb-binding-list">${records.map((r:any)=>`<div class="wb-binding-record"><kbd>${esc(r.key)}</kbd><span>${esc(r.command)}${r.when||r.condition?`<small>${esc(r.when||r.condition)}</small>`:""}</span><small>${esc(r.source||"")}${r.disabled?" · disabled":""}${counts.get(r.key)!>1?" · shared":""}</small></div>`).join("")||'<p class="wb-help">Default shortcuts are available from the application menus.</p>'}</div></section>`;
        ($("wb-keybindings-editor") as HTMLTextAreaElement).addEventListener("input",event=>bindingDrafts.set(keybindingsScope,(event.target as HTMLTextAreaElement).value));
      }else{
        const paths:Array<[string,string,string,boolean]>=[["python.interpreter","Python interpreter","Project environment or python3",false],["idf.path","ESP-IDF SDK","Choose the SDK directory",true],["idf.board","OpenOCD board profile","board/esp32s3-builtin.cfg",false]];
        const languageKeys:Record<string,string>={clangd:"clangd",sourcekit:"sourcekit-lsp",pylsp:"pylsp",gopls:"gopls","typescript-native":"typescript-native"};
        content.innerHTML=`<section class="wb-settings-section"><h3>Language servers</h3>${(state.tools||[]).map((tool:any)=>`<label class="wb-setting-row wb-path-row"><span>${esc(tool.title||tool.kind)}</span><div><input class="wb-text-input" data-setting="languageServers.${esc(languageKeys[tool.kind]||tool.kind)}.path" value="${esc(values[`languageServers.${languageKeys[tool.kind]||tool.kind}.path`]||"")}" placeholder="${esc(tool.path||"Automatic")}"><button class="wb-icon-button" data-tool-choose="${esc(tool.kind)}" title="Choose executable" aria-label="Choose ${esc(tool.title)} executable">${icon("folder")}</button></div></label>`).join("")}<button class="wb-text-button" data-action="woody.language.tools">Show Language Tool Status</button></section><section class="wb-settings-section"><h3>Project and SDK</h3>${paths.map(([key,label,placeholder,directory])=>`<label class="wb-setting-row wb-path-row"><span>${label}</span><div><input class="wb-text-input" data-setting="${key}" value="${esc(values[key]||"")}" placeholder="${placeholder}"><button class="wb-icon-button" data-settings-browse="${key}" data-directory="${directory}" title="Choose path" aria-label="Choose ${label}">${icon("folder")}</button></div></label>`).join("")}</section><section class="wb-settings-section"><h3>Build and debug tools</h3><div class="wb-setting-columns">${["cmake","ninja","swift","go","python","tsc","clang","clang++","lldb-dap","dlv","openocd","gdb"].map(name=>settingInput(`tools.${name}`,name,"Automatic")).join("")}</div><div class="wb-button-row"><button class="wb-button" data-debugger-install="python">Install Python Debugger</button><button class="wb-button" data-debugger-install="go">Install Delve</button></div></section>`;
      }
      const error=state.settings?.error;$("wb-settings-message").textContent=error||"Changes save automatically. Keyboard shortcut changes require Apply.";$("wb-settings-message").classList.toggle("wb-error",!!error);
    }
    if(wasSettingsHidden)requestAnimationFrame(()=>$("wb-settings-dialog").querySelector<HTMLElement>("button")?.focus());
  }
  if(tools&&(wasToolsHidden||changed("tools",[state.tools,state.settings?.installingTool]))){
    $("wb-tools-list").innerHTML=(state.tools||[]).map((tool:any)=>`<div class="wb-tool-row"><span class="wb-status-dot ${tool.available?"":"is-warning"}"></span><div class="wb-tool-description"><strong>${esc(tool.title||tool.kind)}</strong><span>${esc(tool.available?tool.path||"Available":tool.detail||"Not installed")}</span></div>${!tool.available&&["pylsp","gopls","typescript-native"].includes(tool.kind)?`<button class="wb-button" data-tool-install="${esc(tool.kind)}" ${state.settings?.installingTool?"disabled":""}>${state.settings?.installingTool===tool.kind?"Installing…":"Install"}</button>`:""}<button class="wb-icon-button" data-tool-choose="${esc(tool.kind)}" title="Choose executable" aria-label="Choose executable">${icon("folder")}</button></div>`).join("")||'<p class="wb-help">Finding language tools…</p>';
    if(wasToolsHidden)requestAnimationFrame(()=>$("wb-tools-dialog").querySelector<HTMLElement>("button")?.focus());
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
