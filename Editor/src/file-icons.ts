import fileIconTheme from "../../Vendor/VSCodeIcons/theme.json";

type Association = "fileNames" | "fileExtensions" | "languageIds" |
  "folderNames" | "folderNamesExpanded";
type DefaultIcon = "file" | "folder" | "folderExpanded";
type Tables = Partial<Record<Association, Record<string, string>>>;

const dark: Record<DefaultIcon, string> & Tables = fileIconTheme.dark;
const light: Partial<Record<DefaultIcon, string>> & Tables = fileIconTheme.light;

function lookup(table: Record<string, string> | undefined, key: string): string | undefined {
  return table && Object.hasOwn(table, key) ? table[key] : undefined;
}

function associatedIcon(group: Association, key: string, isLight: boolean): string | undefined {
  return (isLight ? lookup(light[group], key) : undefined) ?? lookup(dark[group], key);
}

function defaultIcon(key: DefaultIcon, isLight: boolean): string {
  return (isLight ? light[key] : undefined) ?? dark[key];
}

function image(asset: string): string {
  return `<img class="wb-file-icon" src="vscode-icons/${encodeURIComponent(asset)}" width="18" height="18" alt="" aria-hidden="true" draggable="false">`;
}

function pathNames(path: string) {
  const parts = path.toLowerCase().split("/").filter(Boolean);
  const name = parts.pop() ?? "";
  const parent = parts.pop();
  return {name, prefix: parent ? `${parent}/` : ""};
}

export function fileIcon(path: string, language?: string): string {
  const isLight = document.documentElement.dataset.appearance === "light";
  const {name, prefix} = pathNames(path);
  const named = associatedIcon("fileNames", prefix + name, isLight) ?? associatedIcon("fileNames", name, isLight);
  if (named) return image(named);

  // Match a compound extension such as d.ts before the shorter ts extension.
  const extensions: string[] = [];
  for (let dot = name.indexOf("."); dot !== -1; dot = name.indexOf(".", dot + 1)) {
    extensions.push(name.slice(dot + 1));
  }
  for (const parent of prefix ? [prefix, ""] : [""]) {
    for (const suffix of extensions) {
      const matched = associatedIcon("fileExtensions", parent + suffix, isLight);
      if (matched) return image(matched);
    }
  }

  const forLanguage = language && language !== "plaintext"
    ? associatedIcon("languageIds", language.toLowerCase(), isLight)
    : undefined;
  return image(forLanguage ?? defaultIcon("file", isLight));
}

export function folderIcon(path: string, expanded: boolean): string {
  const isLight = document.documentElement.dataset.appearance === "light";
  const {name, prefix} = pathNames(path);
  const group = expanded ? "folderNamesExpanded" : "folderNames";
  const named = associatedIcon(group, prefix + name, isLight) ?? associatedIcon(group, name, isLight);
  return image(named ?? defaultIcon(expanded ? "folderExpanded" : "folder", isLight));
}
