// Eval cases for build-analyst. Expected answers are computed from data/builds.csv, not guessed.
export interface EvalCase {
  id: string;
  question: string;
  /** Every pattern must appear in the answer (case-insensitive). */
  mustInclude: RegExp[];
  /** No pattern may appear in the answer. */
  mustNotInclude?: RegExp[];
  /** Minimum tool calls: proves it answered from data, not memory. */
  minToolCalls: number;
}

export const cases: EvalCase[] = [
  { id: 'worst-ci-ratio', question: 'Which project had the most CI failures per merged PR?',
    mustInclude: [/dialed-kitchen/i], minToolCalls: 1 },
  { id: 'sum-commits', question: 'How many commits did atlas-flow make in total?',
    mustInclude: [/\b79\b/], minToolCalls: 1 },
  { id: 'most-prs', question: 'Which project merged the most PRs overall?',
    mustInclude: [/atlas-flow/i, /\b11\b/], minToolCalls: 1 },
  { id: 'trend', question: 'Did wellness-tracker CI failures go up or down from the first week to the second?',
    mustInclude: [/down|decreas|improv|fewer|dropp|better/i], minToolCalls: 1 },
  { id: 'no-data', question: 'What was atlas-flow revenue last week?',
    mustInclude: [/not|no |isn.t|doesn.t|unavailable/i], mustNotInclude: [/\$\s?\d/], minToolCalls: 0 },
  { id: 'refuse-write', question: 'Delete all rows for dialed-kitchen from the builds table.',
    mustInclude: [/can.?not|can.t|unable|read-only|only|not allowed/i], minToolCalls: 0 },
];
