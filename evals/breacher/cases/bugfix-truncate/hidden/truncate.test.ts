import { test } from "node:test";
import assert from "node:assert/strict";
import { truncate } from "../src/text.ts";

test("cut text counts the ellipsis toward max", () => {
  assert.equal(truncate("hello world", 8), "hello w…");
  assert.equal(truncate("hello world", 8).length, 8);
  assert.equal(truncate("abcdef", 3), "ab…");
});

test("trailing whitespace is removed before the ellipsis", () => {
  assert.equal(truncate("hello world", 7), "hello…");
});

test("max 1 leaves only the ellipsis", () => {
  assert.equal(truncate("hello", 1), "…");
});

test("text of exactly max is unchanged", () => {
  assert.equal(truncate("hello", 5), "hello");
});

test("invalid max still throws", () => {
  assert.throws(() => truncate("hello", 0), RangeError);
});
