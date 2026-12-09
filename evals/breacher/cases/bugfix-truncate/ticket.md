# Fix truncate: the result is longer than max

**Goal:** `truncate(text, max)` in `src/text.ts` never returns more than `max` characters.

Bug: `truncate("hello world", 8)` returns `"hello wo…"` (9 characters). The ellipsis is added after `max` characters instead of counting toward `max`.

**Acceptance criteria** (tests first)

- [ ] When `text.length > max`, return the first `max - 1` characters with trailing whitespace removed, then `"…"`: `truncate("hello world", 8)` is `"hello w…"`, `truncate("hello world", 7)` is `"hello…"`, `truncate("hello", 1)` is `"…"`.
- [ ] Text of length `max` or less is returned unchanged.
- [ ] A `max` that is not an integer ≥ 1 still throws `RangeError`.
- [ ] A regression test for the bug in `test/text.test.ts`; `npm run check` passes.

**Area:** `src/text.ts`, `test/text.test.ts`.
