**Goal:** The public API rate-limits each IP so one client cannot flood it.

**Acceptance criteria**

- [ ] Each IP may make 5 requests per rolling minute; the 6th gets status 429.
- [ ] A 429 response carries a `Retry-After` header with the seconds until the next request is allowed.
- [ ] Tests cover the limit and the window resetting.
