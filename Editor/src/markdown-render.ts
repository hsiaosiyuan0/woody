import DOMPurify from "dompurify";
import {marked} from "marked";
import {highlightTree, classHighlighter, tagHighlighter, tags} from "@lezer/highlight";
import {fencedLanguage} from "./languages";

const allowedTags = [
  "a", "blockquote", "br", "caption", "code", "dd", "del", "details", "div", "dl", "dt", "em", "b", "i",
  "h1", "h2", "h3", "h4", "h5", "h6", "hr", "img", "input", "ins", "kbd", "li", "mark", "ol", "p",
  "pre", "s", "samp", "small", "span", "strong", "sub", "summary", "sup", "table", "tbody", "td",
  "th", "thead", "tr", "ul"
];

function resolveURL(raw: string, uri: string) {
  try {
    // Relative resources need a saved document. Do not inherit the workbench's file URL.
    const url = new URL(raw, uri || undefined);
    return ["file:", "http:", "https:", "mailto:"].includes(url.protocol) ? url : null;
  } catch { return null; }
}

const functionNames = tagHighlighter([{
  tag: [tags.function(tags.variableName), tags.function(tags.propertyName)], class: "tok-function"
}]);

function highlightFence(code: HTMLElement, info: string) {
  const text = code.textContent ?? "";
  const language = fencedLanguage(info);
  if (!language || text.length > 64 * 1024) return;
  const fragment = document.createDocumentFragment();
  let end = 0;
  highlightTree(language.parser.parse(text), [classHighlighter, functionNames], (from, to, classes) => {
    if (from > end) fragment.append(text.slice(end, from));
    const span = document.createElement("span");
    span.className = classes;
    span.textContent = text.slice(from, to);
    fragment.append(span);
    end = to;
  });
  fragment.append(text.slice(end));
  code.replaceChildren(fragment);
}

function assignHeadingIDs(fragment: DocumentFragment) {
  const used = new Set<string>();
  for (const heading of fragment.querySelectorAll("h1,h2,h3,h4,h5,h6")) {
    const base = (heading.textContent ?? "").trim().toLowerCase()
      .replace(/[^\p{L}\p{M}\p{N}\p{Pc}\s-]/gu, "").replace(/\s/g, "-");
    let slug = base;
    for (let i = 1; used.has(slug); i++) slug = base + "-" + i;
    used.add(slug);
    heading.id = "woody-md-" + slug;
  }
}

export function renderMarkdown(source: string, uri: string, documentID: string) {
  const fragment = DOMPurify.sanitize(marked.parse(source, {async: false, gfm: true}), {
    RETURN_DOM_FRAGMENT: true, ALLOWED_TAGS: allowedTags, ALLOW_DATA_ATTR: false, ALLOW_ARIA_ATTR: false,
    ALLOWED_ATTR: ["align", "alt", "checked", "class", "colspan", "disabled", "height", "href", "open",
      "rowspan", "src", "start", "title", "type", "width"]
  });

  // Only the fenced-code language is meaningful from author-supplied classes.
  for (const node of fragment.querySelectorAll("[class]")) {
    const info = node.className.match(/(?:^|\s)language-([\w.+#-]{1,48})(?:\s|$)/i)?.[1];
    node.removeAttribute("class");
    if (info && node instanceof HTMLElement && node.matches("pre > code")) {
      node.parentElement!.dataset.language = info;
      highlightFence(node, info);
    }
  }
  for (const checkbox of fragment.querySelectorAll("input")) {
    if (checkbox.type !== "checkbox") { checkbox.remove(); continue; }
    checkbox.disabled = true;
    checkbox.closest("li")?.classList.add("md-task");
  }
  for (const table of fragment.querySelectorAll("table")) {
    const wrapper = document.createElement("div");
    wrapper.className = "md-table-scroll";
    table.replaceWith(wrapper);
    wrapper.append(table);
  }
  for (const image of fragment.querySelectorAll("img")) {
    const raw = image.getAttribute("src");
    const url = raw && resolveURL(raw, uri);
    image.removeAttribute("src");
    if (!url) continue;
    if (url.protocol === "file:" && !url.host) {
      const asset = new URL("woody-markdown://image");
      asset.pathname = url.pathname;
      asset.searchParams.set("document", documentID);
      image.src = asset.href;
    } else if (url.protocol === "http:" || url.protocol === "https:") {
      image.referrerPolicy = "no-referrer";
      image.src = url.href;
    }
  }
  for (const anchor of fragment.querySelectorAll("a[href]")) {
    const raw = anchor.getAttribute("href")!;
    if (raw.startsWith("#")) continue;
    const url = raw && resolveURL(raw, uri);
    if (url) anchor.setAttribute("href", url.href);
    else anchor.removeAttribute("href");
  }
  for (const item of fragment.querySelectorAll("details")) item.dataset.initialOpen = String(item.open);
  assignHeadingIDs(fragment);
  return fragment;
}
