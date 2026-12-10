# Lessons
Newest first. Format: date — project — lesson — what I'll do differently.
Checked by `scripts/lessons-format.sh` (in `scripts/check.sh`). How entries get here: `playbook/patterns/lessons-loop.md`.

- 2026-12-09 — Factory — A detective control keyed on who merged is blind when the actors share one login: the merge gate runs as the Commander, so `merged_by` cannot tell them apart and a commit trailer is only forgeable text (OPS-91) — Give each automated actor its own identity before relying on an identity-based alert, and pair any marker with a log it can be checked against (source: `playbook/patterns/modes.md`)
- 2026-12-08 — Factory — Tests that read the real clock pass today and fail later as the date moves past their fixtures (OPS-97) — Give every date-dependent script a clock override env var and fix it in tests, as `REPEATS_NOW` does (source: `tests/status-report-repeats.test.sh`)
- 2026-12-08 — Factory — A command guard that matches text can be bypassed by quoting, variables or a wrapper script, so it is not a boundary (OPS-51, OPS-100) — Put the real limit in credentials (one-repo, least-privilege App token) and keep the guard broad and fail-closed as a second layer (source: `scripts/agent-guard.sh`)
- 2026-12-07 — Scope — Node 26 ships without corepack, so `packageManager` alone does not install pnpm — Install the pinned pnpm directly and use `--frozen-lockfile` locally and in CI (source: `toolbox/registry.md`)
- 2026-12-06 — Factory — A `Bash(...)` pattern in a subagent's `disallowedTools` removes the whole Bash tool, not just that command — Block commands in a `PreToolUse` hook and test that Bash is still available (source: `agents/README.md`)
- 2026-12-06 — Factory — GitHub refuses `--approve` and `--request-changes` on your own PR, and every agent posts as the Commander's account — Review with `--comment` and put the verdict in the round line (source: `skills/sentinel/SKILL.md`)
- 2026-12-04 — Factory — In Strands a string or omitted model means paid AWS Bedrock, silently — Always pass an explicit model object and test that it is not `BedrockModel` (source: `toolbox/audits/strands-agents.md`)
