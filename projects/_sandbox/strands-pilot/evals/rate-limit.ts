// Free tiers rate-limit (Groq: tokens per minute; Gemini: requests per day). A rate-limited
// attempt says nothing about answer quality, so the eval runner waits for the window to reset
// and retries it, a bounded number of times. Evals only: production agents fail fast and
// leave retries to Inngest.
import type { Attempt } from './best-of.ts';

const RATE_LIMITED = /\b429\b|rate limit|RESOURCE_EXHAUSTED|too many requests/i;

export function isRateLimited(message: string): boolean {
  return RATE_LIMITED.test(message);
}

/** Waits between retries; Groq's TPM window is one minute. Worst case adds 90s per attempt. */
export const RATE_LIMIT_WAITS_MS = [30_000, 60_000];

export async function retryRateLimited(
  attempt: () => Promise<Attempt>,
  { waitsMs = RATE_LIMIT_WAITS_MS, sleep = (ms: number) => new Promise<void>((r) => setTimeout(r, ms)) }: {
    waitsMs?: number[];
    sleep?: (ms: number) => Promise<void>;
  } = {},
): Promise<Attempt> {
  let result = await attempt();
  for (const ms of waitsMs) {
    if (!result.rateLimited) break;
    await sleep(ms);
    result = await attempt();
  }
  return result;
}
