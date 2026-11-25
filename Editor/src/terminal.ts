/// <reference path="./style-modules.d.ts" />
import {Terminal, type ITheme} from "@xterm/xterm";
import {FitAddon} from "@xterm/addon-fit";
import {solarIcon} from "./icons";
import "@xterm/xterm/css/xterm.css";

type Emit = (action:string,payload?:any)=>void;
type SessionInfo = {id:string;title?:string;state?:string;cwd?:string;pid?:number|null;exitCode?:number|null};
type Surface = {id:string;info:SessionInfo;container:HTMLElement|null;terminal:Terminal|null;fit:FitAddon|null;pending:string[];pendingLength:number;hasOutput:boolean};
export type TerminalConfiguration = {theme?:any;fontFamily?:string;fontSize?:number;terminalFontSize?:number;terminalFontFamily?:string};
const surfaces = new Map<string,Surface>();
let emit:Emit=()=>{},activeSession="shell",mainVisible=false,serialVisible=false,fitFrame=0;
let configuration:TerminalConfiguration={},menu:HTMLElement|null=null,menuSession="shell",observer:ResizeObserver|null=null;
let appearanceKey="";
let shellOpenRequested=false;
const maximumPending=512*1024;

export function initWebTerminal(callback:Emit){
  emit=callback;
  if(!document.getElementById("woody-terminal-style")){
    const style=document.createElement("style");style.id="woody-terminal-style";style.textContent=`
      #terminal-host,#serial-terminal-host{position:relative;min-width:0;min-height:0;height:100%;overflow:hidden;background:var(--wb-panel,#21252b)}
      .wt-toolbar{height:28px;display:flex;align-items:center;gap:3px;padding:0 8px;border-bottom:1px solid var(--wb-border,#303640);font:13px -apple-system,BlinkMacSystemFont,sans-serif;user-select:none;color:var(--wb-muted,#8f98a7)}
      .wt-tabs{display:flex;align-items:center;gap:3px;min-width:0;overflow:hidden;flex:1}.wt-tab,.wt-action{height:24px;border:0;border-radius:3px;background:none;color:inherit;padding:0 7px;display:inline-flex;align-items:center;gap:6px;cursor:pointer;white-space:nowrap;font:inherit}.wt-tab{min-width:0;max-width:280px}.wt-tab-label{overflow:hidden;text-overflow:ellipsis}.wt-action{width:28px;justify-content:center;flex:none;padding:0}.wt-action>.wb-icon{width:18px;height:18px;flex-basis:18px}.wt-tab>.wt-session-icon{width:15px;height:15px;flex:0 0 15px;color:var(--wb-muted,#8f98a7)}.wt-session-icon.running{color:var(--wb-success,#98c379)}.wt-session-icon.starting{color:var(--wb-warning,#e5c07b)}.wt-tab:hover,.wt-action:hover{background:#ffffff0d;color:var(--wb-fg,#abb2bf)}.wt-tab[aria-selected=true]{background:#ffffff11;color:var(--wb-fg,#d1d7e0)}.wt-tab:focus-visible,.wt-action:focus-visible{outline:1px solid var(--wb-accent,#61afef);outline-offset:-1px}.wt-status{overflow:hidden;text-overflow:ellipsis;white-space:nowrap;font-size:13px}.wt-status:empty{display:none}.wt-surface{position:absolute;inset:29px 0 0;overflow:hidden;padding:4px 8px 2px}.wt-surface[hidden]{display:none!important}.wt-surface .xterm{height:100%}.wt-surface .xterm-viewport{overscroll-behavior:contain}.wt-surface .xterm-screen{outline:none}.wt-empty{position:absolute;inset:31px 12px 8px;display:flex;flex-direction:column;gap:5px;align-items:flex-start;justify-content:flex-start;padding:8px 0;color:var(--wb-muted,#8f98a7);font:13px/1.5 -apple-system,BlinkMacSystemFont,sans-serif;pointer-events:none}.wt-empty strong{font-weight:500;color:var(--wb-fg,#abb2bf)}.wt-empty[hidden]{display:none!important}
      .wt-context{position:fixed;z-index:15000;min-width:204px;padding:4px;background:var(--wb-elevated,#282e39);color:var(--wb-fg,#c5ccd7);border:1px solid var(--wb-border,#424956);border-radius:6px;box-shadow:0 8px 28px #0006;font:13px/1.4 -apple-system,BlinkMacSystemFont,sans-serif;user-select:none}.wt-context button{display:flex;justify-content:space-between;align-items:center;gap:24px;width:100%;padding:6px 9px;border:0;border-radius:3px;background:none;color:inherit;text-align:left;font:inherit;cursor:pointer}.wt-context-label{display:flex;align-items:center;gap:8px}.wt-context-label>.wb-icon{width:16px;height:16px;flex-basis:16px}.wt-context button:hover,.wt-context button:focus{background:#61afef25;outline:0}.wt-context button:disabled{opacity:.4;cursor:default}.wt-context kbd{font:12px -apple-system,BlinkMacSystemFont,sans-serif;color:var(--wb-muted,#8f98a7)}.wt-context hr{height:1px;border:0;background:#ffffff13;margin:4px 3px}
    `;document.head.append(style);
    document.addEventListener("pointerdown",event=>{if(menu&&!menu.contains(event.target as Node))closeMenu(false);},true);
    document.addEventListener("keydown",event=>{if(menu&&event.key==="Escape"){event.preventDefault();event.stopPropagation();closeMenu(true);}},true);
    window.addEventListener("blur",()=>closeMenu(false));
    window.addEventListener("resize",()=>{closeMenu(false);scheduleFit();});
    window.addEventListener("woody:panel-changed",event=>{
      const detail=(event as CustomEvent).detail||{};
      if(detail.visible&&detail.tab==="Terminal")setTerminalVisible(true,activeSession);
      else if(detail.visible&&detail.tab==="Serial")setTerminalVisible(true,"serial");
      else setTerminalVisible(false);
    });
  }
  if(!observer){observer=new ResizeObserver(()=>scheduleFit());for(const id of ["terminal-host","serial-terminal-host"]){const host=document.getElementById(id);if(host)observer.observe(host);}}
}

function surface(id:string):Surface{
  let value=surfaces.get(id);
  if(!value){value={id,info:{id,title:({shell:"zsh",task:"Task",run:"Run",debug:"Debug target",serial:"Serial monitor"} as any)[id]||id,state:"idle"},container:null,terminal:null,fit:null,pending:[],pendingLength:0,hasOutput:false};surfaces.set(id,value);}
  return value;
}
function hostFor(id:string){return document.getElementById(id==="serial"?"serial-terminal-host":"terminal-host");}
function visible(value:Surface){return value.id==="serial"?serialVisible:mainVisible&&value.id===activeSession;}
function button(label:string,title:string,handler:()=>void,className="wt-action"){
  const value=document.createElement("button");value.type="button";value.className=className;value.textContent=label;value.title=title;value.addEventListener("click",handler);return value;
}
function iconButton(title:string,icon:string,handler:()=>void){const value=button("",title,handler);value.setAttribute("aria-label",title);value.innerHTML=solarIcon(icon);return value;}
function theme():ITheme{
  const raw=configuration.theme||{},editor=raw.editor||{},ui=raw.ui||{};
  return{background:ui["window.background"]||"#21252b",foreground:editor.foreground||"#abb2bf",cursor:ui.accent||"#61afef",cursorAccent:ui["window.background"]||"#21252b",selectionBackground:editor.selection||"#67769660",black:"#282c34",red:"#e06c75",green:"#98c379",yellow:"#e5c07b",blue:"#61afef",magenta:"#c678dd",cyan:"#56b6c2",white:"#abb2bf",brightBlack:"#5c6370",brightRed:"#e06c75",brightGreen:"#98c379",brightYellow:"#e5c07b",brightBlue:"#61afef",brightMagenta:"#c678dd",brightCyan:"#56b6c2",brightWhite:"#ffffff"};
}
function options(){return{fontFamily:configuration.terminalFontFamily||configuration.fontFamily||"SFMono-Regular, Menlo, monospace",fontSize:configuration.terminalFontSize||configuration.fontSize||14,lineHeight:1.15,theme:theme()};}
function ensureSurface(value:Surface){
  const host=hostFor(value.id);if(!host)return;
  ensureToolbar(host,value.id==="serial");
  if(!value.container){const element=document.createElement("div");element.className="wt-surface";element.dataset.session=value.id;element.hidden=true;host.append(element);value.container=element;}
  if(!value.terminal){
    const terminal=new Terminal({...options(),cursorBlink:true,cursorStyle:"bar",scrollback:1500,convertEol:false,allowTransparency:false,macOptionIsMeta:false,rightClickSelectsWord:true,scrollOnUserInput:true,disableStdin:value.info.state==="exited"||(value.id!=="shell"&&value.info.state==="idle")});
    const fit=new FitAddon();terminal.loadAddon(fit);terminal.open(value.container);value.terminal=terminal;value.fit=fit;
    terminal.onData(data=>emit("terminal.input",{session:value.id,data}));
    terminal.onBinary(data=>emit("terminal.input",{session:value.id,data:btoa(data),binary:true}));
    terminal.onResize(size=>emit("terminal.resize",{session:value.id,columns:size.cols,rows:size.rows}));
    terminal.onTitleChange(title=>{if(title){value.info.title=title.slice(0,100);renderToolbars();}});
    terminal.attachCustomKeyEventHandler(event=>{
      const key=event.key.toLowerCase(),copy=(event.metaKey&&key==="c")||(event.ctrlKey&&event.shiftKey&&key==="c"),paste=(event.metaKey&&key==="v")||(event.ctrlKey&&event.shiftKey&&key==="v");
      if(copy||paste){if(event.type==="keydown"){event.preventDefault();event.stopPropagation();if(copy){const text=terminal.getSelection();if(text)emit("terminal.copy",{text});}else emit("terminal.paste",{session:value.id});}return false;}return true;
    });
    terminal.textarea?.addEventListener("focus",()=>emit("terminal.focus",{focused:true,session:value.id}));
    terminal.textarea?.addEventListener("blur",()=>emit("terminal.focus",{focused:false,session:value.id}));
    value.container.addEventListener("contextmenu",event=>{event.preventDefault();event.stopPropagation();showMenu(event,value);});
    if(value.pending.length){terminal.write(value.pending.join(""));value.pending=[];value.pendingLength=0;}
  }
}
function ensureToolbar(host:HTMLElement,serial:boolean){
  observer?.observe(host);
  if(host.querySelector(".wt-toolbar"))return;
  const toolbar=document.createElement("div");toolbar.className="wt-toolbar";
  const tabs=document.createElement("div");tabs.className="wt-tabs";tabs.setAttribute("role","tablist");tabs.setAttribute("aria-label",serial?"Serial terminal":"Terminal sessions");toolbar.append(tabs);
  const status=document.createElement("span");status.className="wt-status";toolbar.append(status);
  if(!serial)toolbar.append(iconButton("Restart shell","refresh",()=>emit("terminal.restart",{session:"shell"})));
  toolbar.append(iconButton("Clear terminal","trash",()=>emit("terminal.clear",{session:serial?"serial":activeSession})));
  host.append(toolbar);
  const empty=document.createElement("div");empty.className="wt-empty";empty.hidden=true;host.append(empty);
}
function renderToolbars(){
  for(const serial of [false,true]){
    if(serial&&!serialVisible&&!surfaces.has("serial"))continue;
    const host=document.getElementById(serial?"serial-terminal-host":"terminal-host");if(!host)continue;
    ensureToolbar(host,serial);
    const tabs=host.querySelector(".wt-tabs")!;tabs.replaceChildren();
    const ids=serial?["serial"]:["shell",...(["task","run","debug"].filter(id=>surfaces.has(id)))];
    for(const id of ids){const value=surface(id),title=[value.info.title||id,value.info.cwd,value.info.pid?`PID ${value.info.pid}`:"",value.info.state].filter(Boolean).join(" · ");const tab=button("",title,()=>{if(id!=="serial"){activeSession=id;emit("terminal.select",{session:id});setTerminalVisible(true,id);focusTerminal(id);}},"wt-tab");tab.setAttribute("role","tab");tab.setAttribute("aria-selected",String(serial||id===activeSession));tab.innerHTML=solarIcon(({shell:"terminal",task:"build",run:"play",debug:"debug",serial:"serial"} as Record<string,string>)[id]||"terminal","wt-session-icon "+(value.info.state||"idle"));const label=document.createElement("span");label.className="wt-tab-label";label.textContent=value.info.title||id;tab.append(label);tabs.append(tab);}
    const value=surface(serial?"serial":activeSession),status=host.querySelector<HTMLElement>(".wt-status")!;
    status.textContent=value.info.state==="exited"?`Exited${value.info.exitCode!=null?" · "+value.info.exitCode:""}`:"";
    const empty=host.querySelector<HTMLElement>(".wt-empty")!;
    const idle=value.info.state==="idle"&&!value.hasOutput;
    empty.hidden=!idle;
    if(idle){const strong=document.createElement("strong"),description=document.createElement("span");strong.textContent=serial?"Serial monitor is not running":value.id==="shell"?"Starting shell…":"No interactive process";description.textContent=serial?"Choose a device in ESP-IDF and start Monitor.":value.id==="shell"?"A login zsh session starts in this workspace.":"Run a task with PTY output to use this terminal.";empty.replaceChildren(strong,description);}
  }
}
function scheduleFit(){
  const fitVisible=()=>{for(const value of surfaces.values())if(visible(value)&&value.container&&value.container.clientWidth>20&&value.container.clientHeight>20){try{value.fit?.fit();}catch{}}};
  if(document.visibilityState==="hidden"){fitVisible();return;}
  if(fitFrame)return;fitFrame=requestAnimationFrame(()=>{fitFrame=0;fitVisible();});
}

export function updateTerminalState(state:{sessions?:SessionInfo[];selectedSession?:string}|null|undefined){
  const previous=activeSession;
  if(Array.isArray(state?.sessions)){
    const current=new Set(state.sessions.map(info=>info.id));
    for(const [id,value] of surfaces)if(id!=="shell"&&!current.has(id)){value.terminal?.dispose();value.container?.remove();surfaces.delete(id);}
    const shell=state.sessions.find(info=>info.id==="shell");if(shell&&shell.state!=="idle")shellOpenRequested=false;
  }
  for(const info of state?.sessions||[]){const value=surface(info.id);value.info={...value.info,...info};if(value.terminal)value.terminal.options.disableStdin=info.state==="exited"||(info.id!=="shell"&&info.state==="idle");}
  if(state?.selectedSession&&state.selectedSession!=="serial")activeSession=state.selectedSession;
  renderToolbars();if(mainVisible)setTerminalVisible(true,activeSession);else if(serialVisible)setTerminalVisible(true,"serial");
  if(mainVisible&&previous!==activeSession)focusTerminal(activeSession);
}
export function setTerminalVisible(isVisible:boolean,session="shell"){
  const wasMain=mainVisible,wasSerial=serialVisible,previous=activeSession;
  mainVisible=isVisible&&session!=="serial";serialVisible=isVisible&&session==="serial";
  if(isVisible&&session!=="serial")activeSession=session;
  if(isVisible){ensureSurface(surface(session));}
  for(const value of surfaces.values())if(value.container)value.container.hidden=!visible(value);
  renderToolbars();scheduleFit();
  if(mainVisible&&activeSession==="shell"&&(!wasMain||previous!=="shell"||(surface("shell").info.state==="idle"&&!shellOpenRequested))){shellOpenRequested=true;emit("terminal.open",{session:"shell"});}
  if(isVisible&&((session==="serial"&&!wasSerial)||(session!=="serial"&&!wasMain)))queueMicrotask(()=>focusTerminal(session));
  if(!isVisible){for(const value of surfaces.values())value.terminal?.blur();}
  if(wasSerial&&!serialVisible)surfaces.get("serial")?.terminal?.blur();
}
export function receiveTerminalData(payload:{session?:string;data?:string;reset?:boolean}){
  const value=surface(payload.session||"shell"),data=String(payload.data||"");
  if(payload.reset){value.terminal?.reset();value.pending=[];value.pendingLength=0;value.hasOutput=false;}
  if(data)value.hasOutput=true;
  if(value.terminal)value.terminal.write(data);
  else if(data){value.pending.push(data);value.pendingLength+=data.length;while(value.pendingLength>maximumPending&&value.pending.length){const first=value.pending[0],excess=value.pendingLength-maximumPending;if(first.length<=excess){value.pending.shift();value.pendingLength-=first.length;}else{value.pending[0]=first.slice(excess);value.pendingLength-=excess;}}}
}
export function pasteTerminalText(payload:{session?:string;text:string}){const value=surface(payload.session||activeSession);ensureSurface(value);value.terminal?.paste(String(payload.text));focusTerminal(value.id);}
/** Uses xterm's public input path, including the same onData bridge as keyboard input. */
export function inputTerminalData(payload:{session?:string;data:string}){const value=surface(payload.session||activeSession);ensureSurface(value);value.terminal?.input(String(payload.data),true);}
export function focusTerminal(session=activeSession){const value=surface(session);ensureSurface(value);value.terminal?.focus();scheduleFit();}
export function configureTerminal(config:TerminalConfiguration){configuration=config||{};const next=options(),key=JSON.stringify(next);if(key===appearanceKey)return;appearanceKey=key;for(const value of surfaces.values())if(value.terminal){value.terminal.options.fontFamily=next.fontFamily;value.terminal.options.fontSize=next.fontSize;value.terminal.options.lineHeight=next.lineHeight;value.terminal.options.theme=next.theme;}scheduleFit();}
export function clearTerminal(session=activeSession){const value=surfaces.get(session);value?.terminal?.reset();if(value){value.pending=[];value.pendingLength=0;value.hasOutput=false;}}
export function terminalSnapshot(){return{activeSession,mainVisible,serialVisible,sessions:[...surfaces.values()].map(value=>{const terminal=value.terminal,buffer=terminal?.buffer.active;const lines:string[]=[];if(buffer)for(let i=Math.max(0,buffer.length-80);i<buffer.length;i++)lines.push(buffer.getLine(i)?.translateToString(true)||"");return{id:value.id,state:value.info.state,columns:terminal?.cols,rows:terminal?.rows,pendingCharacters:value.pendingLength,mounted:!!terminal,text:lines.join("\n"),focused:terminal?.textarea===document.activeElement};})};}

function closeMenu(focus:boolean){menu?.remove();menu=null;if(focus)focusTerminal(menuSession);}
function showMenu(event:MouseEvent,value:Surface){
  closeMenu(false);menuSession=value.id;const element=document.createElement("div");element.className="wt-context";element.setAttribute("role","menu");menu=element;
  const item=(label:string,icon:string,key:string,action:()=>void,disabled=false)=>{const button=document.createElement("button");button.type="button";button.setAttribute("role","menuitem");button.disabled=disabled;const text=document.createElement("span");text.className="wt-context-label";text.innerHTML=solarIcon(icon);text.append(document.createTextNode(label));const kbd=document.createElement("kbd");kbd.textContent=key;button.append(text,kbd);button.addEventListener("click",()=>{action();closeMenu(false);focusTerminal(value.id);});element.append(button);};
  const selection=value.terminal?.getSelection()||"";
  item("Copy","copy","⌘C",()=>emit("terminal.copy",{text:selection}),!selection);
  item("Paste","paste","⌘V",()=>emit("terminal.paste",{session:value.id}));
  item("Select All","selectAll","",()=>value.terminal?.selectAll());element.append(document.createElement("hr"));
  item("Clear Terminal","trash","",()=>emit("terminal.clear",{session:value.id}));
  if(value.id==="shell")item("Restart Shell","refresh","",()=>emit("terminal.restart",{session:"shell"}));
  element.addEventListener("keydown",key=>{if(!["ArrowDown","ArrowUp"].includes(key.key))return;key.preventDefault();const buttons=[...element.querySelectorAll<HTMLButtonElement>("button:not(:disabled)")];const index=buttons.indexOf(document.activeElement as HTMLButtonElement);buttons[(index+(key.key==="ArrowDown"?1:buttons.length-1))%buttons.length]?.focus();});
  document.body.append(element);const rect=element.getBoundingClientRect();element.style.left=`${Math.max(4,Math.min(event.clientX,innerWidth-rect.width-4))}px`;element.style.top=`${Math.max(4,Math.min(event.clientY,innerHeight-rect.height-4))}px`;element.querySelector<HTMLButtonElement>("button:not(:disabled)")?.focus();
}
