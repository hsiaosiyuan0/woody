import {expect, test} from "bun:test";
import {Text} from "@codemirror/state";
import {canPreparseDocument} from "./stream-preparse";

test("preparse checks total document length", () => {
  const atLimit = Text.of([...Array(15).fill("a".repeat(4095)), "a".repeat(4096)]);
  const overLimit = Text.of(Array(16).fill("a".repeat(4096)));
  expect(canPreparseDocument(atLimit)).toBe(true);
  expect(canPreparseDocument(overLimit)).toBe(false);
});

test("preparse counts lines even when they are empty", () => {
  expect(canPreparseDocument(Text.of(Array(1000).fill("")))).toBe(true);
  expect(canPreparseDocument(Text.of(Array(1001).fill("")))).toBe(false);
});

test("preparse checks the longest line", () => {
  expect(canPreparseDocument(Text.of(["key", "a".repeat(4096)]))).toBe(true);
  expect(canPreparseDocument(Text.of(["key", "a".repeat(4097)]))).toBe(false);
});
