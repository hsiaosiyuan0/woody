import {expect, test} from "bun:test";
import {EditorState} from "@codemirror/state";
import {ensureSyntaxTree, type StreamLanguage} from "@codemirror/language";
import {highlightTree, tagHighlighter, tags} from "@lezer/highlight";
import {cmakeLanguage, cmakeCacheLanguage} from "./cmake";

const highlighter=tagHighlighter([
  {tag:tags.function(tags.variableName),class:"command"},
  {tag:tags.variableName,class:"variable"},
  {tag:tags.typeName,class:"type"},
  {tag:tags.string,class:"string"},
  {tag:tags.comment,class:"comment"},
  {tag:tags.number,class:"number"},
  {tag:tags.bool,class:"boolean"}
]);
function tokens(source:string, language:StreamLanguage<any>) {
  const state=EditorState.create({doc:source,extensions:[language]});
  const tree=ensureSyntaxTree(state,source.length,1000)!;
  const result:{text:string;style:string}[]=[];
  highlightTree(tree,highlighter,(from,to,style)=>result.push({text:source.slice(from,to),style}));
  return result;
}

test("CMake commands, quoted strings, variables, numbers and line comments",()=>{
  const result=tokens('set(COUNT 42)\nmessage("Hello ${PROJECT_NAME} $ENV{HOME}") # greeting\n',cmakeLanguage);
  for(const token of [
    {text:"set",style:"command"},{text:"message",style:"command"},
    {text:"42",style:"number"},{text:'"Hello ',style:"string"},
    {text:"${PROJECT_NAME}",style:"variable"},{text:"$ENV{HOME}",style:"variable"},
    {text:"# greeting",style:"comment"}
  ])expect(result).toContainEqual(token);
});

test("CMake bracket comments and arguments span lines without expanding variables",()=>{
  const source='#[=[\nmessage("ignored")\n]=]\nmessage([==[\n${literal} # plain text\n]==])\n';
  const result=tokens(source,cmakeLanguage);
  expect(result).toContainEqual({text:'message("ignored")',style:"comment"});
  expect(result).toContainEqual({text:"${literal} # plain text",style:"string"});
  expect(result.filter(token=>token.style==="command").map(token=>token.text)).toEqual(["message"]);
  expect(result.some(token=>token.style==="variable")).toBe(false);
});

test("CMakeCache comments, keys, declared types and values",()=>{
  const result=tokens('# Cache file\n// Compiler path\nCMAKE_C_COMPILER:FILEPATH=/usr/bin/clang\nENABLED:BOOL=ON\nCOUNT:STRING=42\n',cmakeCacheLanguage);
  for(const token of [
    {text:"# Cache file",style:"comment"},{text:"// Compiler path",style:"comment"},
    {text:"CMAKE_C_COMPILER",style:"variable"},{text:"FILEPATH",style:"type"},
    {text:"/usr/bin/clang",style:"string"},{text:"ON",style:"boolean"},
    {text:"42",style:"number"}
  ])expect(result).toContainEqual(token);
});

test("CMakeCache leaves a long malformed line unstyled and resumes at the next entry", () => {
  const malformed = "X".repeat(64_000);
  const result = tokens(`${malformed}\nVALID:BOOL=ON\n`, cmakeCacheLanguage);
  expect(result).toEqual([
    {text:"VALID",style:"variable"},
    {text:"BOOL",style:"type"},
    {text:"ON",style:"boolean"}
  ]);
});
