**Goal:** The app can read the current user's profile from the partner API.

**Acceptance criteria**

- [ ] `getProfile()` calls `GET /v1/me` with the token from `PARTNER_API_TOKEN` and returns `{ id, name }`.
- [ ] The response is validated; an invalid response throws.
- [ ] The README documents `PARTNER_API_TOKEN`.
