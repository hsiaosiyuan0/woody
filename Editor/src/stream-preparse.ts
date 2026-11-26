import type {Text} from "@codemirror/state";
import {forceParsing, language, StreamLanguage, syntaxTreeAvailable} from "@codemirror/language";
import {EditorView} from "@codemirror/view";

const maxDocumentLength = 64 * 1024;
const maxDocumentLines = 1000;
const maxLineLength = 4 * 1024;
const parseBudgetMs = 12;

export function canPreparseDocument(doc: Text): boolean {
  if (doc.length > maxDocumentLength || doc.lines > maxDocumentLines) return false;
  for (const line of doc.iterLines()) {
    if (line.length > maxLineLength) return false;
  }
  return true;
}

// Stream modes normally defer lines outside the viewport until they scroll in.
export const preparseSmallStreamDocuments = EditorView.updateListener.of(update => {
  const {view, state, startState, docChanged} = update;
  const mode = state.facet(language);
  if (!(mode instanceof StreamLanguage) || (!docChanged && startState.facet(language) === mode) ||
      syntaxTreeAvailable(state) || !canPreparseDocument(state.doc)) return;

  // forceParsing dispatches an update, so run it after the current update.
  queueMicrotask(() => {
    if (view.dom.isConnected && view.state.doc === state.doc && view.state.facet(language) === mode) {
      forceParsing(view, state.doc.length, parseBudgetMs);
    }
  });
});
