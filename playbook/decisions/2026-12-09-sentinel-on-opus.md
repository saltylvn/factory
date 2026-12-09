# Decision record: Sentinel back on Opus

## Date
2026-12-09 · Ticket: OPS-246

## Status
accepted. Supersedes `2026-12-09-sentinel-on-sonnet.md` (OPS-235).

## Context
Earlier on 2026-12-09 the Commander moved both reviewer agents to Sonnet (OPS-235). Later the same day the Commander ordered: Sentinel runs on Opus; everything else on Sonnet, except chores that may run on Haiku. The OPS-185 eval no longer gates anything. See `playbook/patterns/usage-efficiency.md`.

## Options considered
1. **Both reviewers on Sonnet** (OPS-235): cheapest. Trade-off: review quality unmeasured.
2. **Sentinel on Opus, slice runners on Sonnet**: best review quality where the verdict is made. Trade-off: higher token spend per review.

## Decision
`agents/sentinel.md` runs on Opus (`model: opus`); `agents/sentinel-team.md` stays on Sonnet.

## Why
It is the Commander's order. Sentinel holds the approval verdict; the slice runners only read slices and report.

## Consequences
Review runs cost more; the 3-round cap on reviews limits spend. Enforced by `tests/agent-models.test.sh`. `ops/identities.tsv` has no model column yet, so nothing to sync.
