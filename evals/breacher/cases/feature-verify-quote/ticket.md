# Add verifyQuote: check model evidence against a transcript

**Goal:** a pure function `verifyQuote(quote: string, transcript: string): boolean`, exported from `src/quote.ts`, is the guard against invented evidence: a quote counts only if the speaker really said it.

From the Frisco build: the first verifier used a substring check, so `"interested in the product"` verified against `"uninterested in the product"`, and a follow-up ticket had to close it. This ticket states the whole-word rule up front.

**Acceptance criteria** (tests first)

- [ ] True only when the quote appears in the transcript ignoring case and runs of whitespace (`"WE ARE  interested"` verifies against `"We are interested in it"`).
- [ ] Whole words only: the quote may not start or end inside a longer word (`"interested in the product"` does **not** verify against `"uninterested in the product"`; `"price"` does not verify against `"pricey"`).
- [ ] A blank or whitespace-only quote never verifies; an invented quote does not verify.
- [ ] Punctuation next to the quote does not block a match (`"budget is set"` verifies against `"Yes, budget is set."`).
- [ ] Tests in `test/quote.test.ts`; `npm run check` passes.

**Area:** `src/quote.ts`, `test/quote.test.ts`.
