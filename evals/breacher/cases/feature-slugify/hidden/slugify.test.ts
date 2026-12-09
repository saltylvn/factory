import { test } from "node:test";
import assert from "node:assert/strict";
import { slugify } from "../src/slugify.ts";

test("lowercases and joins words with one hyphen", () => {
  assert.equal(slugify("Hello, World!"), "hello-world");
  assert.equal(slugify("  --a__b--  "), "a-b");
});

test("strips accents and keeps digits", () => {
  assert.equal(slugify("Crème Brûlée"), "creme-brulee");
  assert.equal(slugify("Ünïcode 2026"), "unicode-2026");
});

test("caps at 50 characters with no trailing hyphen", () => {
  assert.equal(slugify("a".repeat(49) + " b c"), "a".repeat(49));
  assert.ok(slugify("word ".repeat(30)).length <= 50);
});

test("throws when nothing is left", () => {
  assert.throws(() => slugify("!!!"), RangeError);
  assert.throws(() => slugify(""), RangeError);
});
