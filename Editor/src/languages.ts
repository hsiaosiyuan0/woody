import {Language, LanguageSupport, StreamLanguage} from "@codemirror/language";
import {cpp} from "@codemirror/lang-cpp";
import {go} from "@codemirror/lang-go";
import {javascript} from "@codemirror/lang-javascript";
import {markdown, markdownLanguage} from "@codemirror/lang-markdown";
import {python} from "@codemirror/lang-python";
import {shell} from "@codemirror/legacy-modes/mode/shell";
import {swift} from "@codemirror/legacy-modes/mode/swift";
import {yaml} from "@codemirror/legacy-modes/mode/yaml";
import {cmakeLanguage, cmakeCacheLanguage} from "./cmake";
import {jsonLanguage} from "./json";

type Support = Language | LanguageSupport;
const factories = new Map<string, () => Support>([
  ["cpp", cpp], ["go", go], ["python", python],
  ["javascript", javascript], ["javascriptreact", () => javascript({jsx: true})],
  ["typescript", () => javascript({typescript: true})],
  ["typescriptreact", () => javascript({typescript: true, jsx: true})],
  ["swift", () => StreamLanguage.define(swift)], ["shell", () => StreamLanguage.define(shell)],
  ["yaml", () => StreamLanguage.define(yaml)], ["json", () => jsonLanguage],
  ["cmake", () => cmakeLanguage], ["cmake-cache", () => cmakeCacheLanguage]
]);
const aliases = new Map(Object.entries({
  c: "cpp", "c++": "cpp", h: "cpp", hpp: "cpp", golang: "go", py: "python",
  js: "javascript", jsx: "javascriptreact", ts: "typescript", tsx: "typescriptreact",
  jsonc: "json", bash: "shell", sh: "shell", zsh: "shell", yml: "yaml"
}));
const loaded = new Map<string, Support>();

function codeSupport(name: string) {
  const id = aliases.get(name) ?? name;
  const create = factories.get(id);
  if (!create) return null;
  if (!loaded.has(id)) loaded.set(id, create());
  return loaded.get(id)!;
}

export function fencedLanguage(info: string): Language | null {
  const name = info.trim().split(/\s+/, 1)[0].toLowerCase();
  const support = codeSupport(name);
  return support instanceof LanguageSupport ? support.language : support;
}

let markdownSupport: LanguageSupport | undefined;
export function editorLanguage(id: string) {
  if (id === "markdown") {
    return markdownSupport ??= markdown({base: markdownLanguage, codeLanguages: fencedLanguage});
  }
  return codeSupport(id) ?? [];
}
