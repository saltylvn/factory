import assert from 'node:assert/strict';
import { test } from 'node:test';
import { bestOf } from './best-of.ts';

const seq = (...results: boolean[]) => {
  let i = 0;
  const calls = { n: 0 };
  return { calls, run: async () => { calls.n++; return { pass: results[i++]!, problems: results[i - 1] ? [] : [`fail ${i}`] }; } };
};

test('passes at 2 of 3 and stops early once the outcome is settled', async () => {
  for (const [results, pass, passes, runs] of [
    [[true, true], true, 2, 2],
    [[false, false], false, 0, 2],
    [[true, false, true], true, 2, 3],
    [[false, true, false], false, 1, 3],
    [[false, true, true], true, 2, 3],
  ] as const) {
    const s = seq(...results);
    const r = await bestOf(s.run, { runs: 3, need: 2 });
    assert.deepEqual([r.pass, r.passes, r.runs, s.calls.n], [pass, passes, runs, runs], JSON.stringify(results));
  }
});

test('keeps the problems of failed runs', async () => {
  const s = seq(false, false);
  const r = await bestOf(s.run, { runs: 3, need: 2 });
  assert.deepEqual(r.problems, ['fail 1', 'fail 2']);
});
