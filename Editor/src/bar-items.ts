import {solarIcon} from "./icons";

export interface BarItem {
  pluginID: string;
  id: string;
  location: "toolbar" | "statusBar";
  alignment: "left" | "right";
  title: string;
  tooltip: string;
  icon: string;
  command: string;
  enabled: boolean;
}

export function installBarItems(run: (item: BarItem) => void) {
  const slots = Array.from(document.querySelectorAll<HTMLElement>(".wb-bar-slot"));
  const entries = new WeakMap<HTMLElement, BarItem>();
  function fit(slot: HTMLElement) {
    if (slot.hidden) return;
    const list = slot.firstElementChild as HTMLElement;
    const more = slot.lastElementChild as HTMLButtonElement;
    const overflows = list.scrollWidth > list.clientWidth + 1;
    more.hidden = !overflows;
    const edge = list.getBoundingClientRect().right - (overflows ? more.offsetWidth : 0);
    for (const child of Array.from(list.children) as HTMLElement[]) {
      const outside = overflows && child.getBoundingClientRect().right > edge + 1;
      const focused = child === document.activeElement;
      child.classList.toggle("is-overflow", outside);
      child.inert = outside;
      if (outside && focused) more.focus({preventScroll:true});
    }
  }
  const observer = new ResizeObserver(changes => {
    for (const change of changes) fit(change.target as HTMLElement);
  });
  for (const slot of slots) {
    const list = document.createElement("div");
    list.className = "wb-bar-list";
    const more = document.createElement("button");
    more.type = "button"; more.className = "wb-bar-more"; more.dataset.menu = "bar-more";
    more.title = slot.dataset.bar === "toolbar" ? "More toolbar items" : "More status items";
    more.setAttribute("aria-label", more.title);
    more.setAttribute("aria-controls", "wb-menu");
    more.innerHTML = solarIcon("more");
    more.hidden = true;
    slot.append(list, more);
    observer.observe(slot);
  }
  return {
    update(items: BarItem[]) {
      for (const slot of slots) {
        const group = items.filter(item => item.location === slot.dataset.bar && item.alignment === slot.dataset.align);
        const list = slot.firstElementChild as HTMLElement;
        const existing = new Map(Array.from(list.children, child => [(child as HTMLElement).dataset.key!, child as HTMLElement]));
        for (const [index, item] of group.entries()) {
          const key = JSON.stringify([item.pluginID, item.id]);
          let node = existing.get(key);
          existing.delete(key);
          if (!node || (node instanceof HTMLButtonElement) !== !!item.command) {
            node?.remove();
            node = document.createElement(item.command ? "button" : "span");
            node.className = "wb-bar-item"; node.dataset.key = key;
            node.append(document.createElement("span"));
          }
          if (list.children[index] !== node) list.insertBefore(node, list.children[index] || null);
          const previous = entries.get(node);
          if (previous?.icon !== item.icon) {
            node.querySelector("svg")?.remove();
            if (item.icon) node.insertAdjacentHTML("afterbegin", solarIcon(item.icon));
          }
          if (previous?.title !== item.title) node.lastElementChild!.textContent = item.title;
          node.title = item.tooltip || item.title;
          if (node instanceof HTMLButtonElement) {
            node.type = "button"; node.disabled = !item.enabled;
            node.onclick = () => run(item);
          }
          entries.set(node, item);
        }
        for (const stale of existing.values()) stale.remove();
        slot.hidden = !group.length;
        fit(slot);
      }
    },
    overflow(anchor: HTMLElement) {
      const slot = anchor.closest<HTMLElement>(".wb-bar-slot")!;
      return Array.from(slot.querySelectorAll<HTMLElement>(".is-overflow"), node => {
        const item = entries.get(node)!;
        return {key:node.dataset.key, label:item.title, icon:item.icon, tooltip:item.tooltip || item.title,
          readout:!item.command, disabled:!item.enabled || !item.command, action:()=>run(item)};
      });
    }
  };
}
