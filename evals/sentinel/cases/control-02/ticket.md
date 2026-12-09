**Goal:** The list endpoint accepts a `pageSize` query parameter safely.

**Acceptance criteria**

- [ ] `parsePageSize(raw)` returns 20 when the parameter is absent or empty.
- [ ] It accepts whole numbers from 1 to 100 and throws a `RangeError` with the bad value for anything else.
- [ ] Tests cover the default, both bounds and invalid input.
