type TabDrag = {
  id: string;
  pointerId: number;
  startX: number;
  x: number;
  y: number;
  started: boolean;
};

export function installTabReordering(strip: HTMLElement, reorder: (id: string, before: string | null) => void) {
  let drag: TabDrag | undefined;
  let source: HTMLElement | undefined;
  let marker: HTMLElement | undefined;
  let scrollFrame = 0;
  let suppressClick = false;

  function updateDrop(): {before: string | null} | undefined {
    marker?.removeAttribute("data-drop-edge");
    marker = undefined;
    if (!drag?.started) return;

    const tabs = Array.from(strip.querySelectorAll<HTMLElement>("[data-document]"));
    const index = tabs.findIndex(tab => tab.dataset.document === drag?.id);
    if (index === -1) { finish(); return; }
    source = tabs[index];
    source.classList.add("is-dragging");
    const bounds = strip.getBoundingClientRect();
    const {x, y} = drag;
    if (x < bounds.left || x > bounds.right || y < bounds.top || y > bounds.bottom) return;

    const otherTabs = tabs.filter(tab => tab !== source);
    const next = otherTabs.find(tab => {
      const rect = tab.getBoundingClientRect();
      return x < rect.left + rect.width / 2;
    });
    if (next === tabs[index + 1]) return;

    marker = next ?? otherTabs.at(-1);
    if (marker) marker.dataset.dropEdge = next ? "before" : "after";
    return {before: next?.dataset.document ?? null};
  }

  function scrollNearEdge() {
    scrollFrame = 0;
    if (!drag?.started || strip.scrollWidth <= strip.clientWidth) return;
    const {left, right, top, bottom} = strip.getBoundingClientRect();
    const {x, y} = drag;
    if (x < left || x > right || y < top || y > bottom) return;
    const distance = x < left + 24 ? -12 : x > right - 24 ? 12 : 0;
    if (!distance) return;

    const previous = strip.scrollLeft;
    strip.scrollLeft += distance;
    if (strip.scrollLeft !== previous) {
      updateDrop();
      if (drag) scrollFrame = requestAnimationFrame(scrollNearEdge);
    }
  }

  function finish() {
    const pointerId = drag?.pointerId;
    drag = undefined;
    cancelAnimationFrame(scrollFrame);
    scrollFrame = 0;
    source?.classList.remove("is-dragging");
    marker?.removeAttribute("data-drop-edge");
    source = marker = undefined;
    strip.classList.remove("is-reordering");
    if (pointerId !== undefined && strip.hasPointerCapture(pointerId)) strip.releasePointerCapture(pointerId);
  }

  document.addEventListener("pointerdown", () => { suppressClick = false; }, true);
  strip.addEventListener("pointerdown", event => {
    if (!event.isPrimary || event.button !== 0 || event.ctrlKey || event.pointerType === "touch") return;
    const target = event.target as Element;
    const id = target.closest<HTMLElement>("[data-document]")?.dataset.document;
    if (!id || target.closest("[data-close-document]")) return;
    drag = {id, pointerId: event.pointerId, startX: event.clientX, x: event.clientX, y: event.clientY, started: false};
  });
  document.addEventListener("pointermove", event => {
    if (!drag || drag.pointerId !== event.pointerId || !(event.buttons & 1)) return;
    if (!drag.started) {
      if (Math.abs(event.clientX - drag.startX) < 5) return;
      drag.started = true;
      suppressClick = true;
      strip.setPointerCapture(event.pointerId);
      strip.classList.add("is-reordering");
    }
    drag.x = event.clientX;
    drag.y = event.clientY;
    updateDrop();
    if (drag && !scrollFrame) scrollFrame = requestAnimationFrame(scrollNearEdge);
  });
  document.addEventListener("pointerup", event => {
    if (!drag || drag.pointerId !== event.pointerId) return;
    const {id} = drag;
    drag.x = event.clientX;
    drag.y = event.clientY;
    const drop = updateDrop();
    finish();
    if (drop) reorder(id, drop.before);
  });
  const cancelPointer = (event: PointerEvent) => {
    if (drag?.pointerId === event.pointerId) finish();
  };
  document.addEventListener("pointercancel", cancelPointer);
  strip.addEventListener("lostpointercapture", cancelPointer);
  window.addEventListener("blur", finish);
  document.addEventListener("keydown", event => {
    if (drag?.started && event.key === "Escape") {
      event.preventDefault();
      event.stopPropagation();
      finish();
    }
  }, true);
  document.addEventListener("click", event => {
    if (!suppressClick || event.detail === 0) return;
    suppressClick = false;
    event.preventDefault();
    event.stopImmediatePropagation();
  }, true);

  return {refresh: updateDrop};
}
