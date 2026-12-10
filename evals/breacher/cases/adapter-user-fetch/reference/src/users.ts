// Users API adapter. The fetch is injected so tests never touch the network.

export type FetchLike = (url: string) => Promise<{ ok: boolean; status: number; json(): Promise<unknown> }>;
export type User = { id: string; name: string; email: string };

export class UserApiError extends Error {
  readonly status: number | null;
  constructor(message: string, status: number | null, options?: { cause?: unknown }) {
    super(message, options);
    this.name = "UserApiError";
    this.status = status;
  }
}

const BASE = "https://users.example.test/v1/users/";

function isUser(v: unknown): v is User {
  if (typeof v !== "object" || v === null) return false;
  const r = v as Record<string, unknown>;
  return typeof r.id === "string" && typeof r.name === "string" && typeof r.email === "string";
}

export async function getUser(id: string, fetchFn: FetchLike): Promise<User> {
  if (!/^[a-z0-9-]{1,40}$/.test(id)) throw new UserApiError(`invalid user id ${JSON.stringify(id)}`, null);
  let res: Awaited<ReturnType<FetchLike>>;
  try {
    res = await fetchFn(BASE + id);
  } catch (cause) {
    throw new UserApiError(`users API request failed for ${id}`, null, { cause });
  }
  if (!res.ok) throw new UserApiError(`users API returned ${res.status} for ${id}`, res.status);
  let body: unknown;
  try {
    body = await res.json();
  } catch (cause) {
    throw new UserApiError(`users API sent unreadable JSON for ${id}`, res.status, { cause });
  }
  if (!isUser(body)) throw new UserApiError(`users API sent an invalid user for ${id}`, res.status);
  return { id: body.id, name: body.name, email: body.email };
}
