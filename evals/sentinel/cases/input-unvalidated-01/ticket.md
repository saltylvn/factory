**Goal:** A rep approves the proposed CRM update in Slack, optionally editing values first; only valid values are written.

**Acceptance criteria**

- [ ] `approved_diff(proposed, ticked, edits)` keeps only ticked fields; an edited value replaces the proposed one.
- [ ] Ticking or editing a field that was never proposed raises `ValueError`.
- [ ] MEDDICC fields hold an integer 0-3 and date fields an ISO date; anything else is refused.
- [ ] Tests cover each rule.
