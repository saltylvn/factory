import { test } from "node:test";
import assert from "node:assert/strict";
import { verifyQuote } from "../src/quote.ts";

test("ignores case and whitespace runs", () => {
  assert.equal(verifyQuote("WE ARE  interested", "We are interested in it"), true);
});

test("a negated word does not verify", () => {
  assert.equal(verifyQuote("interested in the product", "uninterested in the product"), false);
  assert.equal(verifyQuote("price", "that is pricey"), false);
});

test("blank and invented quotes do not verify", () => {
  assert.equal(verifyQuote("   ", "anything at all"), false);
  assert.equal(verifyQuote("we signed the contract", "we will sign next week"), false);
});

test("punctuation around the quote is fine", () => {
  assert.equal(verifyQuote("budget is set", "Yes, budget is set."), true);
});

test("regex characters in a quote are literal", () => {
  assert.equal(verifyQuote("q3 (maybe)", "it lands in Q3 (maybe) or later"), true);
  assert.equal(verifyQuote("a.c", "abc"), false);
});
