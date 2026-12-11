# Phase 7 design: the War Room reads GitHub only (approved by the Commander, 2026-12-11)

Pattern: ports and adapters, with the new adapter as an anti-corruption layer. One read-only GitHub adapter behind the loader seams that already exist in /Users/tyler/Builder/projects/war-room. The pages and the domain (loop.ts, agents.ts, floor.ts, ops-board.ts) do not change.

## v1 cut line
Live board of every ticket by stage and holder; each agent's actions; Sentinel review rounds; holds and escalations with their reason slug; kill switch state. Not in v1: the 11 metric tickets, the interventions panel, new Payoff metrics.

## What changes
- Delete: src/adapters/linear/* (tag `linear-adapter-last` first), app/actions.ts and the setup save path (the War Room's only write), src/config/linear.ts, src/config/dispatch.ts, load-ticket-activity.ts.
- Move: the dispatch-log line parser and the comment reducer (signed first line, strip control and bidi characters, `Suggested reason:` slug) into src/adapters/github/.
- Swap: load-dashboard.ts and fixture-sources.ts deps to GitHub (rename `linear` to `tickets`, add `killSwitch`). Setup panel becomes a read-only Settings view.
- Untouched: src/adapters/github/github-adapter.ts (PRs, CI), src/domain/* except `Mission.holdReason` and `KillSwitch`.
- one-write.test.ts becomes read-only.test.ts (zero writes).

## Adapter
- Board: one GraphQL query on the queue repo (open issues, 3 pages max; closed in the last 7 days), labels mapped to stages: state:backlog Backlog, todo Todo, in-progress In Progress, in-review In Review, needs-commander Needs Commander, closed completed Done, closed not_planned Canceled. project:<name> to project. Fail closed: an open issue without exactly one state and one project label is skipped and counted.
- Holder: the signer of the newest signed comment ([Breacher] [Sentinel] [Recon] [Planner] [Overwatch]); shown as "signed as", not verified.
- Holds: slug from the newest `Suggested reason:` line while the ticket is needs-commander, else `unexplained`.
- Review rounds: one search query over open PRs; a review starting `[Sentinel] Round N/3` becomes an activity item; verified only if the login is factory-sentinel-agent[bot].
- Dispatch log: GET issues/188/comments (since now-8d) through the existing parser. Settings: GET contents ops/factory-settings.md through the existing parseSettingsDoc.
- Kill switch: .kill-switch and .stand-down are gitignored and live only on the Mac, so the War Room can never read them. Recommended: kill-switch.sh on/off also posts `[Commander] Kill switch on: <reason> since=<iso>` / `[Commander] Kill switch off since=<iso>` on GH-189 via the writer (post before writing the flag on "on"; remove the flag before posting on "off"). The War Room shows "last reported <time>"; no line = "unknown", never "off".
- Cache and rate limit: in-memory TTL 60 s, ETag map for REST GETs (304 is free). About 2 GraphQL requests (about 7 points) plus 3 conditional GETs per refresh; at one refresh a minute about 8% of the hourly GraphQL budget.

## Security
- Credential: the one fine-grained PAT already in Vercel (GITHUB_TOKEN), read-only Issues, Pull requests, Actions, Commit statuses, Contents (add Issues and Contents). No write scope. Vercel env only, Sensitive. Alternative: a reader GitHub App (more code: key plus JWT).
- Untrusted text: Zod-parsed, control/zero-width/bidi stripped, capped at 200 chars, rendered as plain text, never as an href (links only from API url fields under https://github.com/saltylvn/).
- GitHub down: serve the last good board with a "Stale: GitHub unreachable since HH:MM" banner; the page never throws.

## Slices (S1 first; S2, S3, S4, S5 in parallel; S6 last)
1. S1 port and HTTP: model.ts types, config/github.ts, adapters/github/http.ts (ETag cache, GraphQL POST, error mapping, redaction) + tests.
2. S2 board adapter: board.ts, board.schema.ts, comments.ts, fixtures, tests.
3. S3 Factory files adapter: settings, DispatchLog, KillSwitch; moved parser; fixtures, tests.
4. S4 kill-switch mirror (Factory repo, can start now): skills/kill-switch/scripts/kill-switch.sh and its test.
5. S5 view bits: header kill-switch badge and stale banner, holdReason chip on held cards, tests.
6. S6 cutover and removal: wire the loaders, delete the old tracker code, read-only Setup, update smoke test, README/architecture/CLAUDE.md. AC: a case-insensitive search for the old tracker's name in `src` and `app` finds nothing; check, build, smoke green; production shows live tickets.

## Not verified
GraphQL point costs (estimated); whether agent comments post under App logins; PAT expiry; Payoff's FACTORY_BRANCH regex (ops|slty) will not count GH- branches (deferred metrics); src/config/repos.ts still lists mesa.

## Decisions (the Commander, 2026-12-11)
1. The kill-switch mirror on GH-189 (S4): approved.
2. The existing read-only PAT is extended with Issues and Contents read (no reader App): approved.
3. The Setup panel stays as a read-only Settings view: approved.

Order built: S1, then S2, S3, S4 and S5 in parallel, then S6.
