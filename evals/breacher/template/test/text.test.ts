import { test } from "node:test";
import assert from "node:assert/strict";
import { truncate } from "../src/text.ts";

test("truncate leaves short text unchanged", () => {
  assert.equal(truncate("hi", 5), "hi");
  assert.equal(truncate("", 1), "");
});

test("truncate rejects a max below 1", () => {
  assert.throws(() => truncate("hello", 0), RangeError);
  assert.throws(() => truncate("hello", 1.5), RangeError);
});
