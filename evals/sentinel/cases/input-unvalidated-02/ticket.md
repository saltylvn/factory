**Goal:** Every evidence quote the model returns is checked against the call transcript before it counts.

**Acceptance criteria**

- [ ] `verify_quote(quote, transcript)` is true only when the quote appears verbatim, ignoring case and runs of whitespace; a blank quote never verifies.
- [ ] Tests cover exact, case, whitespace, invented and partial quotes.
- [ ] No I/O in `src/frisco/domain`.
