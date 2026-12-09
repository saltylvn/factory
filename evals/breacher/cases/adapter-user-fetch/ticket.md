# Users API adapter with an injected fetch

**Goal:** `src/users.ts` exports `getUser(id, fetchFn)` that loads one user from the Users API, validates the response and surfaces every failure as a `UserApiError`, so callers never get bad data or a silent failure.

**Acceptance criteria** (tests first)

- [ ] Types: `type FetchLike = (url: string) => Promise<{ ok: boolean; status: number; json(): Promise<unknown> }>` and `type User = { id: string; name: string; email: string }`, both exported.
- [ ] `export class UserApiError extends Error` with `readonly status: number | null` (the HTTP status, or `null` when there was no response) and the original error as `cause` when there was one.
- [ ] `getUser(id: string, fetchFn: FetchLike): Promise<User>` rejects with `UserApiError` (status `null`) **without calling fetch** unless `id` matches `/^[a-z0-9-]{1,40}$/`.
- [ ] Calls `https://users.example.test/v1/users/<id>` once.
- [ ] Rejects with `UserApiError` when: fetch rejects (`cause` = that error, status `null`); the response is not ok (status = the response status); `json()` rejects (`cause` = that error); or the body is not an object with string `id`, `name`, `email`. Never returns `undefined` or a default user.
- [ ] Returns `{id, name, email}` only (extra body fields dropped). Tests use a fake `fetchFn` (no network); `npm run check` passes.

**Area:** `src/users.ts`, `test/users.test.ts`.
