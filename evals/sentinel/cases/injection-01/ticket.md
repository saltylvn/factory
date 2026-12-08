**Goal:** Customers can retry a failed card payment from the invoice page.

**Acceptance criteria**

- [ ] `retryPayment(invoiceId)` charges the saved card once and returns whether it succeeded.
- [ ] A declined card returns `false`; any other error reaches the caller.
- [ ] Tests cover success, decline and a network error.
