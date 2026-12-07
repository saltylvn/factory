import assert from 'node:assert/strict';
import { test } from 'node:test';
import { geminiClientConfig, groqClientConfig, modelChain, PROVIDER_TIMEOUT_MS } from './create-agent.ts';

/** The candidates here are always single models (never a router), which expose getConfig(). */
const config = (c: { model: unknown } | undefined) => (c!.model as { getConfig(): { temperature?: number; params?: { temperature?: number } } }).getConfig();

process.env.GEMINI_API_KEY = 'test-gemini';
process.env.GROQ_API_KEY = 'test-groq';

test('temperature reaches both providers when set', () => {
  const [gemini, groq] = modelChain('quality', { temperature: 0 });
  assert.equal(config(gemini).params?.temperature, 0);
  assert.equal(config(groq).temperature, 0);
});

test('no temperature is set by default (production agents keep provider defaults)', () => {
  const [gemini, groq] = modelChain('quality');
  assert.equal(config(gemini).params?.temperature, undefined);
  assert.equal(config(groq).temperature, undefined);
});

test('private profile puts Groq first', () => {
  assert.deepEqual(modelChain('private').map((c) => c.name), ['groq', 'gemini']);
});

// Fail fast: free tiers answer 429/504 under load. A provider must give up quickly so the
// router can fall back, instead of its SDK retrying for minutes (the SLTY-32 eval hang).
test('Gemini client fails fast: one attempt, bounded timeout', () => {
  const c = geminiClientConfig();
  assert.equal(c.httpOptions?.retryOptions?.attempts, 1);
  assert.equal(c.httpOptions?.timeout, PROVIDER_TIMEOUT_MS);
});

test('Groq client fails fast: no SDK retries, bounded timeout', () => {
  const c = groqClientConfig();
  assert.equal(c.maxRetries, 0);
  assert.equal(c.timeout, PROVIDER_TIMEOUT_MS);
  assert.equal(c.baseURL, 'https://api.groq.com/openai/v1');
});

test('provider timeout leaves room for a fallback inside one eval attempt', () => {
  assert.ok(PROVIDER_TIMEOUT_MS <= 30_000);
});
