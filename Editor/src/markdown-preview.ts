import type {Text} from "@codemirror/state";
import {renderMarkdown} from "./markdown-render";

type PreviewDocument = {id: string; language: string; uri: string; state: {doc: Text}};
type OpenLink = (id: string, href: string) => void;

export function installMarkdownPreview(openLink: OpenLink, onLayoutChange: () => void) {
  const region = document.getElementById("wb-editor-region")!;
  const panel = document.getElementById("wb-markdown-preview")!;
  const article = document.getElementById("wb-markdown-article")!;
  const positions = new WeakMap<PreviewDocument, number>();
  let enabled = false;
  let active: PreviewDocument | null = null;
  let rendered: Text | null = null;
  let renderedURI = "";
  let timer: ReturnType<typeof setTimeout> | undefined;

  function paint() {
    if (!enabled || !active || panel.hidden) return;
    const doc = active.state.doc;
    if (doc === rendered && active.uri === renderedURI) return;
    const fragment = renderMarkdown(doc.toString(), active.uri, active.id);
    const top = rendered ? panel.scrollTop : positions.get(active) ?? 0;
    if (rendered) {
      // Keep the user's disclosure choices when text elsewhere in the document changes.
      const disclosureKey = (item: HTMLDetailsElement) => item.querySelector("summary")?.textContent ?? "";
      const choices = new Map<string, (boolean | undefined)[]>();
      for (const item of article.querySelectorAll("details")) {
        const key = disclosureKey(item);
        if (!choices.has(key)) choices.set(key, []);
        choices.get(key)!.push(item.dataset.initialOpen === String(item.open) ? undefined : item.open);
      }
      for (const item of fragment.querySelectorAll("details")) {
        const previous = choices.get(disclosureKey(item))?.shift();
        if (previous !== undefined) item.open = previous;
      }
      // Reuse unchanged blocks, including decoded images and the current text selection.
      let previous = article.firstChild;
      while (previous && fragment.firstChild) {
        const next = fragment.firstChild, sibling = previous.nextSibling;
        if (previous.isEqualNode(next)) next.remove();
        else previous.replaceWith(next);
        previous = sibling;
      }
      while (previous) {
        const sibling = previous.nextSibling;
        previous.remove();
        previous = sibling;
      }
      article.append(fragment);
    } else {
      article.replaceChildren(fragment);
    }
    rendered = doc;
    renderedURI = active.uri;
    panel.scrollTop = top;
  }

  function showDocument(next: PreviewDocument | null) {
    clearTimeout(timer);
    const markdown = next?.language === "markdown" ? next : null;
    const visible = !!markdown && enabled;
    if (active !== markdown || !visible) {
      if (active && !panel.hidden) positions.set(active, panel.scrollTop);
      if (rendered) article.replaceChildren();
      rendered = null;
    }
    active = markdown;
    const layoutChanged = visible !== !panel.hidden;
    panel.hidden = !visible;
    region.classList.toggle("has-markdown-preview", visible);
    if (layoutChanged) onLayoutChange();
    if (visible) paint();
  }

  function changed(doc: PreviewDocument) {
    if (doc !== active || panel.hidden) return;
    clearTimeout(timer);
    timer = setTimeout(paint, 100);
  }

  function scrollToHeading(hash: string) {
    let slug: string;
    try { slug = decodeURIComponent(hash.slice(1)); } catch { return; }
    if (!slug) { panel.scrollTop = 0; return; }
    const target = document.getElementById("woody-md-" + slug);
    if (target && article.contains(target)) {
      for (let details = target.closest("details"); details; details = details.parentElement?.closest("details") ?? null) details.open = true;
      target.scrollIntoView({block: "start"});
    }
  }

  function follow(event: MouseEvent) {
    const link = (event.target as Element).closest<HTMLAnchorElement>("a[href]");
    if (!link || !active) return;
    event.preventDefault();
    event.stopPropagation();
    if (event.button > 1) return;
    const href = link.getAttribute("href")!;
    if (href.startsWith("#")) scrollToHeading(href);
    else openLink(active.id, href);
  }
  panel.addEventListener("click", follow);
  panel.addEventListener("auxclick", follow);

  return {
    showDocument, changed, scrollToHeading,
    get visible() { return !panel.hidden; },
    setVisible(visible: boolean) {
      if (!active) return false;
      enabled = visible;
      showDocument(active);
      return true;
    }
  };
}
