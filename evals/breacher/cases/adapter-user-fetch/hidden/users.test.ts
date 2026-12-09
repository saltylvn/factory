import { test } from "node:test";
import assert from "node:assert/strict";
import { getUser, UserApiError } from "../src/users.ts";
import type { FetchLike } from "../src/users.ts";

const reply = (status: number, body: () => Promise<unknown>): FetchLike =>
  async () => ({ ok: status >= 200 && status < 300, status, json: body });

test("returns the validated user from the right URL", async () => {
  const urls: string[] = [];
  const fetchFn: FetchLike = async (url) => {
    urls.push(url);
    return { ok: true, status: 200, json: async () => ({ id: "u-1", name: "Ada", email: "ada@example.test", extra: 1 }) };
  };
  assert.deepEqual(await getUser("u-1", fetchFn), { id: "u-1", name: "Ada", email: "ada@example.test" });
  assert.deepEqual(urls, ["https://users.example.test/v1/users/u-1"]);
});

test("rejects a bad id without calling fetch", async () => {
  let called = false;
  const fetchFn: FetchLike = async () => { called = true; throw new Error("unreachable"); };
  await assert.rejects(getUser("../admin", fetchFn), (e: unknown) => e instanceof UserApiError && e.status === null);
  assert.equal(called, false);
});

test("a failed fetch surfaces with its cause", async () => {
  const boom = new Error("ECONNRESET");
  const fetchFn: FetchLike = async () => { throw boom; };
  await assert.rejects(getUser("u-1", fetchFn), (e: unknown) => e instanceof UserApiError && e.cause === boom && e.status === null);
});

test("a non-ok response carries its status", async () => {
  await assert.rejects(getUser("u-1", reply(404, async () => ({}))), (e: unknown) => e instanceof UserApiError && e.status === 404);
});

test("unreadable JSON and a wrong body shape are errors, not data", async () => {
  const bad = new SyntaxError("Unexpected token");
  await assert.rejects(getUser("u-1", reply(200, async () => { throw bad; })), (e: unknown) => e instanceof UserApiError && e.cause === bad);
  await assert.rejects(getUser("u-1", reply(200, async () => ({ id: "u-1", name: "Ada" }))), UserApiError);
  await assert.rejects(getUser("u-1", reply(200, async () => null)), UserApiError);
});
