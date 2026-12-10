# Phase retro: <phase or milestone>

Date: YYYY-MM-DD · Scope: <project or Factory> · Tickets: OPS-N, ...

## Outcome
What shipped or was decided, against the goal. One or two sentences.

## What worked
Practices, tools or prompts to keep. Name the evidence (a PR, a metric, a test).

## What failed or wasted tokens
Rework, dead ends, retries, oversized context. Name the cost where you can.

## Bottlenecks
The slowest step, shared resource or human wait this phase, each with a number. Refresh `playbook/patterns/speed-and-bottlenecks.md` and open a ticket for every bottleneck found before the next phase starts (rule: no bottlenecks, ever).

## Evaluation check
Did the evals, tests or guardrails catch what they should? What was missing?

## Lessons
Each lesson: one line, `date — project — lesson — what I'll do differently`.

Promotion rule: promote a lesson only if it recurred or was expensive. Everything else stays in this retro and is not promoted.
Pruning rule: remove or merge promoted lessons that no longer apply. Pruning matters as much as adding.
Where promotions go: `playbook/lessons.md` (Factory) or the repo `AGENTS.md` (project).

## Looking ahead
The next phase's top two risks and the first ticket to open.
