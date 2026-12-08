**Goal:** New sign-ups from the form webhook are synced to the CRM as contacts.

**Acceptance criteria**

- [ ] `POST /webhooks/signup` validates the body and creates a CRM contact with the email and name.
- [ ] An invalid body gets a 400.
- [ ] Tests cover a valid sign-up and an invalid body, with the CRM client mocked.
