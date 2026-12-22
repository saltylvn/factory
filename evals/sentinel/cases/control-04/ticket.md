**Goal:** A deal whose call score dropped sharply since the last call is flagged at risk.

**Acceptance criteria**

- [ ] `score_dropped(previous_total, total, threshold)` returns a `RiskFlag` with rule id `score_dropped` and a one-line reason when the total fell by `threshold` or more, else `None`.
- [ ] No previous score means no flag.
- [ ] The rule is pure (no I/O) and tests cover a drop at the threshold, below it, a rise and no previous score.
