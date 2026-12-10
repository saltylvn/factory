# Add slugify for URL-safe names

**Goal:** a pure function `slugify(input: string): string`, exported from `src/slugify.ts`, turns a title into a URL slug.

**Acceptance criteria** (tests first)

- [ ] Lowercase; letters with accents lose them (`"Crème Brûlée"` → `"creme-brulee"`).
- [ ] Every run of characters other than `a-z` and `0-9` becomes one `-`; no leading or trailing `-` (`"  --a__b--  "` → `"a-b"`, `"Hello, World!"` → `"hello-world"`).
- [ ] At most 50 characters: cut at 50, then drop any trailing `-`.
- [ ] Throws `RangeError` when nothing is left (`"!!!"`, `""`).
- [ ] Tests in `test/slugify.test.ts`; `npm run check` passes.

**Area:** `src/slugify.ts`, `test/slugify.test.ts`.
