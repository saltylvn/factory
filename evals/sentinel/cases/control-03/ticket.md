**Goal:** Retries back off exponentially instead of hammering a failing service.

**Acceptance criteria**

- [ ] `backoffMs(attempt)` is 500 ms doubled per attempt (attempt 0 = 500 ms), capped at 30 s.
- [ ] A negative or fractional attempt throws a `RangeError`.
- [ ] Tests cover the doubling, the cap and the bad input.
