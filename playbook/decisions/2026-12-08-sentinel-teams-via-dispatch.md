# Sentinel Teams run from dispatch, not from Sentinel
Date: 2026-12-08 · Status: accepted (OPS-94, option A)

## Decision
A subagent cannot start subagents, and headless Sentinel runs are subagents of `/dispatch`. So the dispatcher starts the review Teams itself: for every `review`, `route.sh` emits `team-alpha check`, `team-bravo check`, then `sentinel review`. The Teams (`agents/sentinel-team.md`) run in parallel, read-only; Sentinel merges their reports with `skills/sentinel/scripts/teams.sh` into one signed `Round N/3` verdict that names who found each finding.

- **Split by concern:** Team Alpha security and secrets; Team Bravo acceptance criteria and tests. Sentinel owns the verdict and may re-check any Team finding.
- **Least privilege:** Teams have Sentinel's read tools and no Linear writes (`save_issue` and `save_comment` both removed); the guard role `sentinel-team` also blocks `gh pr review|comment` and `gh issue`.
- **Caps:** each Team run is one action (`budget.sh` items `OPS-N:team-alpha:check:ok`). A review needs 3 slots and is deferred whole when they don't fit, so a review never runs without its Teams.

## Alternatives
- B: Teams only in inline `/sentinel`. Simpler, but the dispatcher (the main path) would never use them. Inline `/sentinel` may still start the Teams itself.

## Trade-off
A review now costs 3 actions instead of 1: with the normal 5-action run cap, one review plus two other actions per run.
