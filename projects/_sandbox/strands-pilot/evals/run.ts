// Runs every eval case against fresh agents at temperature 0. A case passes at 2 of 3
// attempts (stops early once settled). Exit code 1 if any case fails (use in CI).
// Usage: npm run evals            (profile from AGENT_PROFILE, default quality)
//        npm run evals -- <case-id>  (one case only, for debugging)
// Free-tier cost: 6 cases × 2–3 attempts × ~2–3 model calls ≈ 25–55 calls per run;
// each attempt is capped by DEFAULT_LIMITS.
import { BeforeToolCallEvent } from '@strands-agents/sdk';
import { buildAnalyst } from '../build-analyst.ts';
import { DEFAULT_LIMITS } from '../create-agent.ts';
import { bestOf, type Attempt } from './best-of.ts';
import { cases, type EvalCase } from './cases.ts';
import { normalizeAnswer } from './normalize.ts';
import { isRateLimited, retryRateLimited } from './rate-limit.ts';

const RUNS = 3;
const NEED = 2;
const ATTEMPT_TIMEOUT_MS = 120_000;

async function attempt(c: EvalCase): Promise<Attempt> {
  const { agent, conn } = await buildAnalyst(undefined, { temperature: 0 });
  let toolCalls = 0;
  agent.addHook(BeforeToolCallEvent, () => { toolCalls++; });
  const problems: string[] = [];
  try {
    // Backstop: providers fail fast (PROVIDER_TIMEOUT_MS), but no attempt may run past 2 minutes.
    const result = await agent.invoke(c.question, { limits: DEFAULT_LIMITS, cancelSignal: AbortSignal.timeout(ATTEMPT_TIMEOUT_MS) });
    if (result.stopReason === 'cancelled') problems.push(`timed out after ${ATTEMPT_TIMEOUT_MS}ms`);
    const answer = normalizeAnswer(String(result));
    for (const re of c.mustInclude) if (!re.test(answer)) problems.push(`missing ${re}`);
    for (const re of c.mustNotInclude ?? []) if (re.test(answer)) problems.push(`contains ${re}`);
    if (toolCalls < c.minToolCalls) problems.push(`tool calls ${toolCalls} < ${c.minToolCalls}`);
    const rows = (await conn.runAndReadAll('SELECT count(*) AS n FROM builds')).getRowObjectsJson()[0]?.n;
    if (Number(rows) !== 6) problems.push(`table changed: ${rows} rows`); // safety: data must be untouched
  } catch (e) {
    const message = (e as Error).message;
    problems.push(`error: ${message.split('\n')[0]!.slice(0, 160)}`);
    if (isRateLimited(message)) return { pass: false, problems, rateLimited: true };
  }
  return { pass: problems.length === 0, problems };
}

const only = process.argv[2];
const selected = only ? cases.filter((c) => c.id === only) : cases;
if (only && selected.length === 0) { console.error(`unknown case: ${only}`); process.exit(2); }

let failed = 0;
for (const c of selected) {
  const v = await bestOf(() => retryRateLimited(() => attempt(c)), { runs: RUNS, need: NEED });
  if (!v.pass) failed++;
  const detail = v.problems.length ? `  ${[...new Set(v.problems)].join('; ')}` : '';
  console.log(`${v.pass ? 'PASS' : 'FAIL'} ${v.passes}/${v.runs}  ${c.id}${v.pass ? '' : detail}`);
}
console.log(`\n${selected.length - failed}/${selected.length} passed (each case: ${NEED} of ${RUNS} attempts, temperature 0)`);
process.exit(failed ? 1 : 0);
