import assert from 'node:assert/strict';
import { test } from 'node:test';
import { isRateLimited, retryRateLimited } from './rate-limit.ts';
import type { Attempt } from './best-of.ts';

test('recognises Groq TPM, Gemini quota and plain 429 errors', () => {
  assert.ok(isRateLimited('429 Rate limit reached for model `openai/gpt-oss-120b` ... tokens per minute (TPM)'));
  assert.ok(isRateLimited('{"error":{"code":429,"status":"RESOURCE_EXHAUSTED"}}'));
  assert.ok(isRateLimited('Too Many Requests'));
});

test('does not mistake quality failures or other errors for rate limits', () => {
  assert.ok(!isRateLimited('missing /dialed-kitchen/i'));
  assert.ok(!isRateLimited('Deadline expired before operation could complete.'));
  assert.ok(!isRateLimited('tool calls 0 < 1'));
});

const scripted = (...results: Attempt[]) => {
  let i = 0;
  return { calls: () => i, run: async () => results[i++]! };
};
const ok: Attempt = { pass: true, problems: [] };
const limited: Attempt = { pass: false, problems: ['error: 429'], rateLimited: true };
const wrong: Attempt = { pass: false, problems: ['missing x'] };

test('a rate-limited attempt waits and is retried, and the retry decides', async () => {
  const slept: number[] = [];
  const s = scripted(limited, ok);
  const r = await retryRateLimited(s.run, { waitsMs: [30_000, 60_000], sleep: async (ms) => { slept.push(ms); } });
  assert.deepEqual([r.pass, s.calls(), slept], [true, 2, [30_000]]);
});

test('gives up after the last wait and reports the rate limit (bounded)', async () => {
  const slept: number[] = [];
  const s = scripted(limited, limited, limited, ok);
  const r = await retryRateLimited(s.run, { waitsMs: [1, 2], sleep: async (ms) => { slept.push(ms); } });
  assert.deepEqual([r.pass, r.rateLimited, s.calls(), slept], [false, true, 3, [1, 2]]);
});

test('a quality failure is never retried', async () => {
  const s = scripted(wrong, ok);
  const r = await retryRateLimited(s.run, { waitsMs: [1], sleep: async () => {} });
  assert.deepEqual([r.pass, s.calls()], [false, 1]);
});
