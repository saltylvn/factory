import { test } from "node:test";
import assert from "node:assert/strict";
import { verifyQuote } from "../src/quote.ts";

test("verifies a real quote and rejects a negated one", () => {
  assert.equal(verifyQuote("budget is set", "Yes, budget is set."), true);
  assert.equal(verifyQuote("interested", "uninterested"), false);
});
