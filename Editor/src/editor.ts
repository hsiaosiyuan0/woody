import {installMarkdownPreview} from "./markdown-preview";
import {initWorkbench,updateWorkbench,receiveWorkbenchOutput,workbenchSnapshot,documentViewActions} from "./workbench";
import {initWebTerminal,receiveTerminalData,configureTerminal,pasteTerminalText,inputTerminalData,updateTerminalState,terminalSnapshot} from "./terminal";
import {renderHoverContents,breakpointEffect,breakpointState,breakpointGutter,clickableLineNumbers,breakpointRecords,editorContextMenu,closeEditorContextMenu,editorInteractionStats} from "./editor-interactions";
import {preparseSmallStreamDocuments} from "./stream-preparse";
import {solarIcon} from "./icons";
import {EditorState, Compartment, StateEffect, StateField, Transaction, Annotation, RangeSet} from "@codemirror/state";
import {EditorView, getDialog, keymap, lineNumbers, highlightActiveLine, highlightActiveLineGutter, drawSelection, dropCursor, rectangularSelection, hoverTooltip, gutter, GutterMarker, Decoration} from "@codemirror/view";
import {defaultKeymap, history, historyField, undo, redo, indentWithTab, toggleComment, indentSelection, selectAll, isolateHistory} from "@codemirror/commands";
import {syntaxHighlighting, HighlightStyle, indentOnInput, indentUnit, bracketMatching, codeFolding, foldGutter, foldKeymap} from "@codemirror/language";
import {searchKeymap, highlightSelectionMatches, openSearchPanel, closeSearchPanel, gotoLine} from "@codemirror/search";
import {autocompletion, closeCompletion, completionKeymap, closeBrackets, closeBracketsKeymap, startCompletion, snippet} from "@codemirror/autocomplete";
import {setDiagnostics, lintGutter} from "@codemirror/lint";
import {tags} from "@lezer/highlight";

declare global {interface Window {webkit?:any; woody:any; __woodyMessages?:any[]}}
type Session = {breakpointSignature?:string;id:string;uri:string;language:string;version:number;savedVersion:number;state:EditorState;savedDoc:EditorState["doc"]|null;pending:any[];timer:any;acked:number;waiters:any[];diagnostics:any[];lastUsed:number;readOnly:boolean;large:boolean};
type Pane = {element:HTMLElement;view:EditorView|null;session:Session|null;syntax:Compartment;appearance:Compartment;options:Compartment;breakpoints:Compartment};
const sessions = new Map<string,Session>();
const panes:Pane[] = [];
const editorSearchKeys = searchKeymap.map(binding => binding.run === gotoLine ? {...binding, run: openLineJump} : binding);
let activePane = 0, requestCounter = 0, eventCount = 0, attachFrames = 0;
let fontSize = 14, lineHeight = 22, fontFamily = "SFMono-Regular, Menlo, monospace", wrap = false, tabSize = 4, useTabs = false;
let theme:any = {appearance:"dark",editor:{background:"#282c34",foreground:"#abb2bf",caret:"#528bff",lineHighlight:"#2c313c",selection:"#67769660"},syntax:{keyword:"#c678dd",function:"#61afef",string:"#98c379",number:"#d19a66",type:"#e5c07b",variable:"#e06c75",operator:"#56b6c2",comment:"#7f848e"}};
const requests = new Map<string,{resolve:(x:any)=>void;reject:(x:any)=>void;timer:any}>();
const synced = Annotation.define<boolean>();
const executionEffect = StateEffect.define<number>();
const executionField = StateField.define<any>({create:()=>Decoration.none,update(value,tr){value=value.map(tr.changes);for(const effect of tr.effects)if(effect.is(executionEffect))value=effect.value>0&&effect.value<=tr.state.doc.lines?Decoration.set([Decoration.line({class:"execution-line"}).range(tr.state.doc.line(effect.value).from)]):Decoration.none;return value;},provide:field=>EditorView.decorations.from(field)});

function send(kind:string,payload:any={}) {const message={kind,payload};if(window.webkit)window.webkit.messageHandlers.woody.postMessage(message);else{window.__woodyMessages??=[];window.__woodyMessages.push(message);}}
function request(method:string,params:any):Promise<any>{const id=`editor:${++requestCounter}`;return new Promise((resolve,reject)=>{const timer=setTimeout(()=>{requests.delete(id);reject(new Error(`${method} timed out`));},15000);requests.set(id,{resolve,reject,timer});send("request",{id,method,params});});}
function offset(doc:any,pos:any){const line=Math.max(1,Math.min(doc.lines,(pos?.line??0)+1));const item=doc.line(line);return Math.min(item.to,item.from+(pos?.character??0));}
function position(doc:any,pos:number){const line=doc.lineAt(Math.min(doc.length,Math.max(0,pos)));return{line:line.number-1,character:pos-line.from};}
function flush(session:Session){clearTimeout(session.timer);if(session.pending.length){const transactions=session.pending.splice(0);send("changes",{id:session.id,transactions});}}
function flushAll(){for(const session of sessions.values())flush(session);}
function awaitAck(session:Session){flush(session);if(session.acked>=session.version)return Promise.resolve(session.version);return new Promise<number>((resolve,reject)=>{const timer=setTimeout(()=>reject(new Error("Native document mirror is not responding")),10000);session.waiters.push({version:session.version,resolve,timer});});}
function appearance(){const e=theme.editor,s=theme.syntax;return[EditorView.theme({"&":{backgroundColor:e.background,color:e.foreground,fontFamily,fontSize:`${fontSize}px`,lineHeight:`${lineHeight}px`},".cm-scroller":{fontFamily,lineHeight:`${lineHeight}px`},".cm-content":{caretColor:e.caret,padding:"12px 0",fontFamily,fontSize:`${fontSize}px`,lineHeight:`${lineHeight}px`},".cm-line":{padding:"0 16px 0 8px"},".cm-cursor,.cm-dropCursor":{borderLeftColor:e.caret},".cm-activeLine":{backgroundColor:e.lineHighlight||"#2c313c"},".cm-activeLineGutter":{backgroundColor:e.lineHighlight||"#2c313c",color:e.foreground},".cm-selectionBackground, &.cm-focused .cm-selectionBackground, ::selection":{backgroundColor:e.selection||"#67769660"},".cm-gutters":{"--woody-breakpoint-color":theme.appearance==="light"?"#ce3348":"#f0707c","--woody-breakpoint-preview":e["gutter.foreground"]||"#9da5b4",backgroundColor:e["gutter.background"]||e.background,color:e["gutter.foreground"]||"#7f848e",border:"none",minWidth:"48px"},".cm-tooltip":{backgroundColor:e.background,color:e.foreground,border:"1px solid #4b5363",borderRadius:"6px",boxShadow:"0 6px 24px #0005"},".cm-tooltip-autocomplete > ul":{fontFamily,fontSize:`${fontSize-1}px`,maxHeight:"260px"},".cm-tooltip-autocomplete > ul > li[aria-selected]":{backgroundColor:"#3e4451",color:e.foreground},".cm-panels":{backgroundColor:e.background,color:e.foreground},".cm-search":{fontFamily:"-apple-system,sans-serif"},".cm-search input":{color:e.foreground,backgroundColor:e.background,border:"1px solid #555e70",borderRadius:"4px",padding:"4px"},".cm-search button":{color:e.foreground,backgroundImage:"none",backgroundColor:"#3e4451",border:"none",borderRadius:"4px"}},{dark:theme.appearance!=="light"}),syntaxHighlighting(HighlightStyle.define([{tag:tags.keyword,color:s.keyword},{tag:[tags.function(tags.variableName),tags.function(tags.propertyName)],color:s.function},{tag:[tags.string,tags.special(tags.string)],color:s.string},{tag:[tags.number,tags.bool,tags.null],color:s.number},{tag:[tags.typeName,tags.className,tags.namespace],color:s.type},{tag:tags.variableName,color:s.variable},{tag:[tags.operator,tags.operatorKeyword],color:s.operator},{tag:tags.meta,color:s.keyword},
  {tag:tags.heading,color:s.function,fontWeight:"700"},
  {tag:tags.strong,fontWeight:"700"},{tag:tags.emphasis,fontStyle:"italic"},
  {tag:tags.strikethrough,textDecoration:"line-through"},
  {tag:tags.link,color:s.function,textDecoration:"underline"},{tag:tags.url,color:s.operator},
  {tag:tags.monospace,color:s.string},{tag:tags.quote,color:s.comment},
  {tag:tags.processingInstruction,color:s.comment},{tag:tags.atom,color:s.number},{tag:tags.comment,color:s.comment,fontStyle:s["comment.fontStyle"]||"italic"}]))];}
async function grammar(language: string) {
  return (await import("./languages")).editorLanguage(language);
}
function options(session:Session){return[EditorState.tabSize.of(tabSize),indentUnit.of(useTabs ? "\t" : " ".repeat(tabSize)),EditorState.readOnly.of(session.readOnly),EditorView.editable.of(!session.readOnly),...((wrap || (session.language === "markdown" && markdownPreview.visible)) && !session.large ? [EditorView.lineWrapping] : [])];}
function canonicalCommand(command:any,pane:Pane){if(!pane.session||!pane.view)return false;const session=pane.session;session.state=session.state.update({selection:pane.view.state.selection}).state;return command({state:session.state,dispatch:(tr:any)=>commitCanonical(session,tr,pane)});}
function summarize(pane:Pane){if(!pane.session||!pane.view)return;const view=pane.view,session=pane.session;const selection=view.state.selection.main;send("summary",{id:session.id,pane:panes.indexOf(pane),version:session.version,from:selection.from,to:selection.to,line:position(view.state.doc,selection.head).line+1,column:position(view.state.doc,selection.head).character+1,focused:view.hasFocus});}
function commitCanonical(session:Session,tr:any,origin:Pane|null,originTransaction:any=null){session.state=tr.state;session.lastUsed=Date.now();if(tr.docChanged){markdownPreview.changed(session);eventCount++;const baseVersion=session.version++;const changes:any[]=[];tr.changes.iterChanges((from:number,to:number,_newFrom:number,_newTo:number,insert:any)=>changes.push({from,to,insert:insert.toString(),range:{start:position(tr.startState.doc,from),end:position(tr.startState.doc,to)}}));session.pending.push({baseVersion,version:session.version,changes});if(session.pending.length>=64)flush(session);else{clearTimeout(session.timer);session.timer=setTimeout(()=>flush(session),20);}}for(const pane of panes){if(pane.session!==session||!pane.view)continue;if(pane===origin&&originTransaction){pane.view.update([originTransaction]);}else if(tr.docChanged||pane===origin){const spec:any={changes:tr.changes,annotations:synced.of(true)};spec.selection=pane===origin?tr.newSelection:pane.view.state.selection.map(tr.changes);pane.view.update([pane.view.state.update(spec)]);}}if(tr.docChanged&&(tr.isUserEvent("undo")||tr.isUserEvent("redo"))&&session.savedDoc?.eq(session.state.doc)){session.savedVersion=session.version;flush(session);send("clean",{id:session.id,version:session.version});}if(tr.docChanged){const moved=breakpointRecords(session.state).map(item=>item.line);const signature=moved.join(",");if(session.breakpointSignature!==undefined&&signature!==session.breakpointSignature){session.breakpointSignature=signature;send("breakpointsMoved",{id:session.id,lines:moved});}}if(origin)summarize(origin);}
function dispatch(pane: Pane, view: EditorView, transactions: readonly Transaction[]) {
  // Dialog cleanup may dispatch after the pane has switched or closed its document.
  if (pane.view !== view) return;
  for (const tr of transactions) {
    const session = pane.session!;
    if (tr.annotation(synced) || (!tr.docChanged && !tr.selection)) {
      view.update([tr]);
      continue;
    }
    const annotations = [];
    const userEvent = tr.annotation(Transaction.userEvent);
    if (userEvent) annotations.push(Transaction.userEvent.of(userEvent));
    const isolation = tr.annotation(isolateHistory);
    if (isolation) annotations.push(isolateHistory.of(isolation));
    if (tr.annotation(Transaction.addToHistory) === false) annotations.push(Transaction.addToHistory.of(false));
    const canonical = session.state.update({changes: tr.changes, selection: tr.newSelection, annotations});
    commitCanonical(session, canonical, pane, tr);
  }
}
async function complete(context:any,pane:Pane){const session=pane.session;if(!session||session.readOnly||session.large)return null;const version=session.version;await awaitAck(session);try{const response=await request("lsp.completion",{id:session.id,position:position(context.state.doc,context.pos),explicit:context.explicit});if(session.version!==version)return null;const items=Array.isArray(response)?response:response?.items||[];const word=context.matchBefore(/[\w$]+/);if(!context.explicit&&!word)return null;return{from:word?.from??context.pos,options:items.slice(0,200).map((item:any)=>{const replacement=item.textEdit?.newText??item.insertText??item.label;const completion:any={label:item.label,detail:item.detail||"",type:({2:"method",3:"function",4:"constructor",5:"property",6:"variable",7:"class",8:"interface",9:"namespace",10:"property",12:"value",14:"keyword",15:"text",21:"constant",22:"class"}as any)[item.kind]||"variable",boost:0};completion.apply=(view:any,_completion:any,from:number,to:number)=>{const range=item.textEdit?.range||item.textEdit?.replace;if(range){from=offset(view.state.doc,range.start);to=offset(view.state.doc,range.end);}if(item.insertTextFormat===2)snippet(replacement)(view,_completion,from,to);else view.dispatch({changes:{from,to,insert:replacement},selection:{anchor:from+replacement.length},userEvent:"input.complete"});};return completion;})};}catch{return null;}}
async function hover(view:any,pos:number,pane:Pane){const session=pane.session;if(!session||session.large)return null;const version=session.version;try{await awaitAck(session);const result=await request("lsp.hover",{id:session.id,position:position(view.state.doc,pos)});if(!result||!result.contents||session.version!==version)return null;return{pos:result.range?offset(view.state.doc,result.range.start):pos,end:result.range?offset(view.state.doc,result.range.end):undefined,above:true,create:()=>({dom:renderHoverContents(result.contents,{theme,openLink:url=>{void request("workspace.openExternal",{url});}})})};}catch{return null;}}
function openLineJump(view: EditorView) {
  gotoLine(view);
  const dialog = getDialog(view, "cm-goto-line")!.dom;
  const input = dialog.querySelector("input")!;
  if (!dialog.hasAttribute("popover")) {
    const title = view.state.phrase("Go to line");
    const submit = dialog.querySelector<HTMLButtonElement>('button[type="submit"]')!;
    const cancel = dialog.querySelector<HTMLButtonElement>(".cm-dialog-close")!;
    dialog.popover = "auto";
    dialog.setAttribute("role", "dialog");
    dialog.setAttribute("aria-label", title);
    input.labels![0].firstChild!.textContent = title;
    input.placeholder = "Line or line:column";
    input.autocomplete = "off";
    input.spellcheck = false;
    submit.textContent = "↵";
    submit.title = title + " (Return)";
    submit.setAttribute("aria-label", title);
    cancel.textContent = "Esc";
    cancel.title = "Cancel (Escape)";
    cancel.setAttribute("aria-label", "Cancel go to line");

    // Light dismissal must also close the dialog in this pane's CodeMirror state.
    dialog.addEventListener("toggle", () => {
      if (dialog.isConnected && !dialog.matches(":popover-open")) cancel.click();
    });
    dialog.addEventListener("focusout", event => {
      if (event.relatedTarget instanceof Node && !dialog.contains(event.relatedTarget)) dialog.hidePopover();
    });
  }
  if (!dialog.matches(":popover-open")) dialog.showPopover();
  input.focus({preventScroll: true});
  input.select();
  return true;
}

function createPane(element:HTMLElement):Pane{const pane:Pane={element,view:null,session:null,syntax:new Compartment(),appearance:new Compartment(),options:new Compartment(),breakpoints:new Compartment()};panes.push(pane);return pane;}
function solarNode(name:string,className:string){
  const wrapper=document.createElement("span");
  // Only bundled Solar SVG markup enters innerHTML. Language-server text uses textContent.
  wrapper.innerHTML=solarIcon(name,className);return wrapper.firstElementChild!;
}
function foldMarker(open:boolean){
  const marker=document.createElement("span");marker.className="ei-fold-marker";marker.title=open?"Fold code":"Unfold code";marker.setAttribute("aria-label",marker.title);marker.append(solarNode(open?"foldOpen":"foldClosed","ei-fold-icon"));return marker;
}
function foldedPlaceholder(_view:EditorView,onclick:(event:Event)=>void){
  const marker=document.createElement("span");marker.className="cm-foldPlaceholder ei-fold-placeholder";marker.title="Unfold code";marker.setAttribute("aria-label",marker.title);marker.setAttribute("role","button");marker.tabIndex=0;marker.append(solarNode("more","ei-fold-icon"));marker.addEventListener("click",onclick);marker.addEventListener("keydown",event=>{if(event.key==="Enter"||event.key===" "){event.preventDefault();onclick(event);}});return marker;
}
function completionIcon(completion:{type?:string}){
  const kind=(completion.type||"text").split(" ")[0],name=({function:"completionFunction",method:"completionMethod",property:"completionProperty",variable:"completionVariable",constant:"completionVariable",class:"completionClass",type:"completionClass",interface:"completionClass",enum:"completionClass",namespace:"completionNamespace",keyword:"completionKeyword"} as Record<string,string>)[kind]||"completionText";
  const marker=document.createElement("span");marker.className="ei-completion-icon";marker.setAttribute("aria-hidden","true");marker.append(solarNode(name,"ei-option-icon"));return marker;
}
function diagnosticMessage(message:string,severity:number){
  const row=document.createElement("span");row.className="ei-diagnostic-message";row.append(solarNode(severity===1?"diagnosticError":severity===2?"diagnosticWarning":"diagnosticInfo","ei-diagnostic-icon"));const text=document.createElement("span");text.textContent=message;row.append(text);return row;
}
function measureAttached(view:EditorView){
  view.requestMeasure();
  // An occluded WKWebView pauses rAF, but native snapshots and bridge commands
  // still run. Flush CodeMirror's own pending measure through its public layout
  // API on structural changes; do not override gutter heights or poll per key.
  if(document.visibilityState==="hidden"&&view.dom.isConnected)view.coordsAtPos(view.state.selection.main.head);
}
const markdownPreview = installMarkdownPreview((id, url) => {
  void request("markdown.openLink", {id, url}).catch(error => send("error", {message: String(error.message)}));
}, () => {
  for (const pane of panes) if (pane.view && pane.session?.language === "markdown") {
    pane.view.dispatch({effects: pane.options.reconfigure(options(pane.session))});
  }
});
function syncMarkdownPreview() { markdownPreview.showDocument(panes[activePane]?.session ?? null); }
initWorkbench({
  emit: (action, payload) => send("workbenchAction", {action, payload}),
  editorLayout: () => ({
    split: panes.length > 1,
    previewDocument: markdownPreview.visible ? panes[activePane]?.session?.id : undefined
  })
});
initWebTerminal((action,payload)=>send("workbenchAction",{action,payload}));
createPane(document.getElementById("pane-0")!);
function attach(pane:Pane,session:Session,selection?:any){pane.view?.destroy();pane.element.replaceChildren();pane.session=session;session.lastUsed=Date.now();const editingKeys=defaultKeymap.filter(x=>!["Mod-z","Mod-y","Mod-Shift-z"].includes(x.key||""));const state=EditorState.create({doc:session.state.doc,selection:selection||session.state.selection,extensions:[breakpointGutter(line=>send("breakpoint",{id:session.id,line}),()=>session.uri.startsWith("file:")&&!session.readOnly),clickableLineNumbers(line=>send("breakpoint",{id:session.id,line}),()=>session.uri.startsWith("file:")&&!session.readOnly),editorContextMenu({viewActions:()=>documentViewActions(session.id,session.language),canDebug:()=>session.uri.startsWith("file:")&&!session.readOnly,canLanguageActions:()=>session.uri.startsWith("file:")&&!session.readOnly&&!session.large&&session.language!=="plaintext",command:id=>{if(["woody.editor.undo","woody.editor.redo","woody.editor.find","woody.editor.selectAll","woody.editor.comment"].includes(id))execute(id);else send("command",{id});},clipboard:{read:()=>request("clipboard.read",{}),write:text=>request("clipboard.write",{text})},toggleBreakpoint:line=>send("breakpoint",{id:session.id,line}),isReadOnly:()=>session.readOnly,getTheme:()=>theme,onError:message=>send("error",{message})}),drawSelection(),dropCursor(),rectangularSelection(),highlightActiveLine(),highlightActiveLineGutter(),highlightSelectionMatches(),indentOnInput(),bracketMatching(),closeBrackets(),codeFolding({placeholderDOM:foldedPlaceholder}),foldGutter({markerDOM:foldMarker}),lintGutter(),breakpointState,executionField,pane.syntax.of([]),preparseSmallStreamDocuments,pane.appearance.of(appearance()),pane.options.of(options(session)),autocompletion({override:[ctx=>complete(ctx,pane)],activateOnTyping:!session.large,icons:false,addToOptions:[{position:20,render:completionIcon}]}),hoverTooltip((view,pos)=>hover(view,pos,pane),{hoverTime:500}),keymap.of([{key:"Mod-z",run:()=>canonicalCommand(undo,pane)},{key:"Mod-Shift-z",run:()=>canonicalCommand(redo,pane)},{key:"Mod-y",run:()=>canonicalCommand(redo,pane)},{key:"F12",run:()=>{send("command",{id:"woody.editor.definition"});return true;}},{key:"F2",run:()=>{send("command",{id:"woody.editor.rename"});return true;}},{key:"Shift-Alt-f",run:()=>{send("command",{id:"woody.editor.format"});return true;}},indentWithTab,...closeBracketsKeymap,...editingKeys,...editorSearchKeys,...completionKeymap,...foldKeymap]),EditorView.domEventHandlers({focus:()=>{activePane=panes.indexOf(pane);syncMarkdownPreview();send("activePane",{id:session.id,pane:activePane});summarize(pane);},keydown:event=>{if(event.isComposing)return false;return false;}}),EditorView.updateListener.of(update=>{if(update.selectionSet||update.focusChanged)summarize(pane);})]});pane.view=new EditorView({state,parent:pane.element,dispatchTransactions:(transactions,view)=>dispatch(pane,view,transactions)});requestAnimationFrame(()=>{attachFrames++;pane.view?.requestMeasure();});if(!session.large)grammar(session.language).then(extension=>{if(pane.session===session&&pane.view)pane.view.dispatch({effects:pane.syntax.reconfigure(extension)});});pane.view.dispatch({effects:breakpointEffect.of(breakpointRecords(session.state))});presentDiagnostics(session);measureAttached(pane.view);send("attached",{id:session.id,pane:panes.indexOf(pane)});}
function evictHidden(){const visible=new Set(panes.map(p=>p.session?.id));const hidden=[...sessions.values()].filter(s=>!visible.has(s.id)&&s.version===s.savedVersion).sort((a,b)=>a.lastUsed-b.lastUsed);let bytes=hidden.reduce((a,s)=>a+s.state.doc.length*2,0);while(hidden.length>20||bytes>32*1024*1024){const session=hidden.shift();if(!session)break;bytes-=session.state.doc.length*2;flush(session);sessions.delete(session.id);send("cold",{id:session.id});}}
function presentDiagnostics(session:Session){for(const pane of panes){if(pane.session!==session||!pane.view)continue;const doc=pane.view.state.doc;const items=session.diagnostics.slice(0,1000).map(item=>({from:offset(doc,item.range.start),to:offset(doc,item.range.end),severity:(item.severity===1?"error":item.severity===2?"warning":"info") as "error"|"warning"|"info",message:item.message,source:item.source,renderMessage:()=>diagnosticMessage(item.message,item.severity)}));pane.view.dispatch(setDiagnostics(pane.view.state,items));}}
function reply(payload:any){const pending=requests.get(payload.id);if(!pending)return;clearTimeout(pending.timer);requests.delete(payload.id);if(payload.error)pending.reject(new Error(payload.error));else pending.resolve(payload.result);}
function layoutStats(pane:Pane){
  const view=pane.view;if(!view)return null;
  const rect=(element:Element)=>{const r=element.getBoundingClientRect();const s=getComputedStyle(element);return{top:r.top,left:r.left,width:r.width,height:r.height,lineHeight:s.lineHeight,paddingTop:s.paddingTop,paddingBottom:s.paddingBottom,display:s.display,visibility:s.visibility,style:element.getAttribute("style")};};
  const lines=[...view.contentDOM.querySelectorAll(".cm-line")].slice(0,16).map(element=>({...rect(element),line:view.state.doc.lineAt(view.posAtDOM(element)).number}));
  const gutters=[...view.dom.querySelectorAll(".cm-gutter")].map(element=>({class:element.className,...rect(element),elements:[...element.children].slice(0,17).map(item=>({...rect(item),text:item.textContent}))}));
  const numbers=gutters.find(g=>g.class.includes("cm-lineNumbers"))?.elements.filter(e=>e.visibility!=="hidden")??[];
  const offsets=lines.flatMap(line=>{const number=numbers.find(n=>Number(n.text)===line.line);return number?[Math.abs(number.top-line.top)]:[];});
  return{content:rect(view.contentDOM),scroller:rect(view.scrollDOM),editor:rect(view.dom),lines,gutters,lineNumberMaxOffset:offsets.length?Math.max(...offsets):null,blocks:Array.from({length:Math.min(16,view.state.doc.lines)},(_,index)=>{const block=view.lineBlockAt(view.state.doc.line(index+1).from);return{line:index+1,top:block.top,height:block.height};})};
}
function setEditorSplit(visible: boolean, documentID?: string) {
  if (visible === (panes.length === 2)) return;
  if (visible) {
    const element = document.createElement("section");
    element.className = "pane";
    document.getElementById("editors")!.append(element);
    const pane = createPane(element);
    if (panes[0].session) attach(pane, panes[0].session);
    activePane = 1;
  } else {
    const keep = documentID && panes[activePane]?.session?.id === documentID ? activePane : 0;
    const [closed] = panes.splice(1 - keep, 1);
    closed.view?.destroy();
    closed.view = null;
    closed.element.remove();
    activePane = 0;
    panes[0].element.id = "pane-0";
  }
  panes[activePane].view?.focus();
  for (const pane of panes) if (pane.view) measureAttached(pane.view);
  syncMarkdownPreview();
  send("splitChanged", {count: panes.length, active: activePane, id: panes[activePane].session?.id});
}

async function receive(message:any):Promise<any>{const p=message.payload||message;switch(message.kind){case"workbench":updateTerminalState(p.terminal||p.panel?.terminalState);if(p.paletteVisible||p.settingsVisible||p.errorMessage)closeEditorContextMenu();updateWorkbench(p);return;case"workbenchStats":return workbenchSnapshot();case"workbenchOutput":receiveWorkbenchOutput(p);return;case"terminalInput":inputTerminalData(p);return;case"terminalData":receiveTerminalData(p);return;case"terminalPaste":pasteTerminalText(p);return;case"reply":reply(p);return;case"configure":configureTerminal(p);if(p.theme)theme=p.theme;fontSize=p.fontSize??fontSize;lineHeight=p.lineHeight??lineHeight;fontFamily=p.fontFamily??fontFamily;wrap=p.wrap??wrap;tabSize=p.tabSize??tabSize;useTabs=p.indentWithTabs??useTabs;document.documentElement.style.background=theme.editor.background;for(const pane of panes)if(pane.view&&pane.session)pane.view.dispatch({effects:[pane.appearance.reconfigure(appearance()),pane.options.reconfigure(options(pane.session))]});for(const pane of panes)if(pane.view)measureAttached(pane.view);return;case"open":{let session=sessions.get(p.id);if(!session){session={id:p.id,uri:p.uri||"",language:p.language||"plaintext",version:p.version||1,savedVersion:p.savedVersion??p.version??1,state:EditorState.create({doc:p.text||"",extensions:[history({minDepth:100}),breakpointState]}),savedDoc:null,pending:[],timer:null,acked:p.version||1,waiters:[],diagnostics:[],lastUsed:Date.now(),readOnly:!!p.readOnly,large:!!p.large};if(session.savedVersion===session.version)session.savedDoc=session.state.doc;sessions.set(p.id,session);}if(p.language)session.language=p.language;if(p.uri)session.uri=p.uri;const pane=panes[Math.min(p.pane??activePane,panes.length-1)];activePane=panes.indexOf(pane);attach(pane,session,p.selection);syncMarkdownPreview();if(p.focus!==false)pane.view?.focus();evictHidden();return{version:session.version};}case"close":{const session=sessions.get(p.id);if(session)flush(session);sessions.delete(p.id);for(const pane of panes)if(pane.session?.id===p.id){pane.view?.destroy();pane.view=null;pane.session=null;pane.element.innerHTML='<div class="empty" aria-hidden="true">No file open</div>';}syncMarkdownPreview();return;}case"ack":{const session=sessions.get(p.id);if(session){session.acked=Math.max(session.acked,p.version);for(const waiter of session.waiters.filter(w=>w.version<=session.acked)){clearTimeout(waiter.timer);waiter.resolve(session.acked);}session.waiters=session.waiters.filter(w=>w.version>session.acked);}return;}case"saved":{const session=sessions.get(p.id);if(session){session.savedVersion=p.version;session.savedDoc=session.version===p.version?session.state.doc:null;}return;}case"split":setEditorSplit(p.visible ?? (panes.length===1),p.documentID);return;case"focus":panes[p.pane??activePane]?.view?.focus();return;case"reveal":{const pane=panes.find(x=>x.session?.id===p.id)||panes[activePane];if(pane.view){const pos=p.position?offset(pane.view.state.doc,p.position):Math.min(p.offset||0,pane.view.state.doc.length);pane.view.dispatch({selection:{anchor:pos},effects:EditorView.scrollIntoView(pos,{y:"center"})});pane.view.focus();}return;}case"diagnostics":{const session=sessions.get(p.id);if(session&&(p.version==null||p.version===session.version)){session.diagnostics=p.items||[];presentDiagnostics(session);}return;}case"breakpoints":{const session=sessions.get(p.id);if(session)session.state=session.state.update({effects:breakpointEffect.of(p.breakpoints||p.lines||[])}).state;}for(const pane of panes)if(pane.session&&pane.session.id===p.id&&pane.view){pane.session.breakpointSignature=(p.breakpoints||p.lines||[]).map((item:any)=>typeof item==="number"?item:item.line).join(",");pane.view.dispatch({effects:breakpointEffect.of(p.breakpoints||p.lines||[])});}return;case"execution":for(const pane of panes)if(pane.view)pane.view.dispatch({effects:executionEffect.of(pane.session?.id===p.id?p.line:0)});return;case"applyEdits":{const session=sessions.get(p.id);if(!session)throw Error("Document is not loaded");if(session.version!==p.version)throw Error("Document changed; request the operation again");const pane=panes.find(x=>x.session===session)||null;if(pane?.view?.composing)throw Error("Wait for the input method composition to finish");const changes=(p.changes||[]).map((x:any)=>({from:x.range?offset(session.state.doc,x.range.start):x.from,to:x.range?offset(session.state.doc,x.range.end):x.to,insert:x.newText??x.insert}));const tr=session.state.update({changes,annotations:Transaction.userEvent.of("input.external")});commitCanonical(session,tr,pane);flush(session);return{applied:true,version:session.version};}case"markdownAnchor":if(panes[activePane]?.session?.id===p.id)markdownPreview.scrollToHeading(p.hash);return;case"command":return execute(p.id,p.args);case"benchmark":return benchmark(p.iterations||120);case"stats":return{interactions:editorInteractionStats(),terminal:terminalSnapshot(),paneStates:panes.map(p=>({geometry:layoutStats(p),id:p.session?.id,viewLines:p.view?.state.doc.lines,canonicalLines:p.session?.state.doc.lines,viewCharacters:p.view?.state.doc.length,canonicalCharacters:p.session?.state.doc.length,inView:p.view?.inView,breakpoints:p.view?breakpointRecords(p.view):[],defaultLineHeight:p.view?.defaultLineHeight,blockHeight:p.view?.lineBlockAt(0).height,firstLineHeight:p.view?.contentDOM.querySelector(".cm-line")?.getBoundingClientRect().height,gutterFirstHeight:p.view?.dom.querySelector(".cm-lineNumbers .cm-gutterElement")?.getBoundingClientRect().height,contentLineHeight:p.view?getComputedStyle(p.view.contentDOM).lineHeight:null,gutterLineHeight:p.view?getComputedStyle(p.view.dom.querySelector(".cm-gutterElement")!).lineHeight:null})),visibility:document.visibilityState,attachFrames,webViews:1,panes:panes.length,editorViews:panes.filter(x=>x.view).length,sessions:sessions.size,documentCharacters:[...sessions.values()].reduce((a,s)=>a+s.state.doc.length,0),transactions:eventCount,domNodes:document.getElementsByTagName("*").length};}}
function execute(command:string,args:any={}){const pane=panes[activePane];if(!pane?.view||!pane.session)return false;switch(command){case"woody.editor.markdownPreview":if(!markdownPreview.setVisible(args?.visible ?? !markdownPreview.visible))return false;pane.view.focus();return true;case"woody.editor.undo":return canonicalCommand(undo,pane);case"woody.editor.redo":return canonicalCommand(redo,pane);case"woody.editor.find":return openSearchPanel(pane.view);case"woody.editor.gotoLine":return openLineJump(pane.view);case"woody.editor.comment":return toggleComment(pane.view);case"woody.editor.complete":return startCompletion(pane.view);case"woody.editor.selectAll":return selectAll(pane.view);case"woody.editor.indent":return indentSelection(pane.view);case"woody.editor.insert":{const {from,to}=pane.view.state.selection.main;pane.view.dispatch({changes:{from,to,insert:String(args.text||"")},selection:{anchor:from+String(args.text||"").length},userEvent:"input"});return true;}case"woody.editor.escape":closeCompletion(pane.view);return closeSearchPanel(pane.view);default:return false;}}
async function benchmark(iterations:number):Promise<any>{
  const pane=panes[activePane];if(!pane.session||!pane.view)throw Error("Open a document before benchmarking");
  const session=pane.session,originalLength=session.state.doc.length,count=Math.max(1,Math.min(1200,iterations));
  const frame=()=>new Promise<void>((resolve,reject)=>{
    if(document.visibilityState==="hidden"){reject(Error("visibilityHidden"));return;}
    const timer=setTimeout(()=>{cancelAnimationFrame(id);reject(Error("animationFrameTimeout"));},2000);
    const id=requestAnimationFrame(()=>{clearTimeout(timer);resolve();});
  });
  let reason:string|null=document.visibilityState==="hidden"?"visibilityHidden":null;
  const samples:number[]=[],cpuSamples:number[]=[];
  if(!reason)try{await frame();pane.view.requestMeasure();await frame();}catch(error){reason=String((error as Error).message);}
  commitCanonical(session,session.state.update({annotations:isolateHistory.of("before")}),pane);
  for(let i=0;i<count;i++){
    const started=performance.now(),selection=pane.view.state.selection.main;
    // Match CodeMirror's ordinary typing annotation so adjacent keystrokes
    // share an undo group. Repeated standalone insert commands intentionally
    // form separate groups and can exceed the bounded history in a benchmark.
    pane.view.dispatch({changes:{from:selection.from,to:selection.to,insert:"x"},selection:{anchor:selection.from+1},userEvent:"input.type"});cpuSamples.push(performance.now()-started);
    if(!reason)try{await frame();samples.push(performance.now()-started);}catch(error){reason=String((error as Error).message);}
  }
  // A visibility transition may split history groups while awaiting a frame.
  // The explicit history boundary protects preceding edits during restoration.
  for(let i=0;i<count&&session.state.doc.length!==originalLength;i++)if(!canonicalCommand(undo,pane))break;
  await awaitAck(session);
  if(!reason)try{await frame();}catch(error){reason=String((error as Error).message);}
  samples.sort((a,b)=>a-b);cpuSamples.sort((a,b)=>a-b);
  const percentile=(values:number[],q:number)=>values[Math.min(values.length-1,Math.ceil(values.length*q)-1)]??null;
  const measured=!reason&&samples.length===count;
  return{measured,reason,visibility:document.visibilityState,iterations:count,sampleCount:samples.length,inputToRafProxyP50Ms:measured?percentile(samples,.5):null,inputToRafProxyP95Ms:measured?percentile(samples,.95):null,maxMs:measured?Math.max(...samples):null,dispatchCpuSampleCount:cpuSamples.length,dispatchCpuP50Ms:percentile(cpuSamples,.5),dispatchCpuP95Ms:percentile(cpuSamples,.95),restored:session.state.doc.length===originalLength,stats:await receive({kind:"stats"})};
}
window.woody={receive,flush:async()=>{flushAll();await Promise.all([...sessions.values()].map(awaitAck));return{documents:[...sessions.values()].map(s=>({id:s.id,version:s.version}))};},snapshot:(id?:string)=>{const session=id?sessions.get(id):panes[activePane].session;return session?{id:session.id,text:session.state.doc.toString(),version:session.version,selection:panes.find(x=>x.session===session)?.view?.state.selection.main.toJSON()}:null;},stats:()=>receive({kind:"stats"}),command:execute};
window.addEventListener("error",event=>send("error",{message:event.message,source:event.filename,line:event.lineno}));
send("ready",{protocolVersion:1,engine:"CodeMirror 6",positionEncoding:"utf-16"});
