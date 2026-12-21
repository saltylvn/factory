# Speed and bottlenecks (living page)

First measured 2026-12-09 (SLTY-273), during the Factory v1 sprint. This page records what slows the Factory, the evidence, the fix and its ticket, so every future build starts from the same numbers. **Refresh it at each phase retro** (commands at the bottom); a number older than its phase is a guess.

## The rule: no bottlenecks, ever

Commander rule 2026-12-09. The Factory is run smoothly, efficiently and strategically, so that bottlenecks do not build up in the first place. *Never* is the standard, not a promise that nothing will ever wait: what is never allowed is a bottleneck that is unnoticed, unowned, or left unfixed past the next phase.

Pattern: **theory of constraints.** A system moves at the speed of its slowest step, so improving anything else changes nothing. Find the constraint, fix that, then look for the next one. The builder cap of 4 to 5 is a **work-in-progress limit** (Little's law: more work in flight only lengthens every wait).

How it is held, one habit per stage and the reason for each:

1. **Design:** every design doc names the slowest step, shared resource, hot file or human wait it adds, and how it is designed out or bounded. *Why:* the cheapest time to remove a bottleneck is before it exists. (Wired into the system-design skill by SLTY-275.)
2. **Build:** no new serial queue, hot file, unbounded shared resource or step that waits on a person when a script can decide, without a stated reason in the PR. Builders add one `Friction:` line to their end-of-build comment when something slowed them (SLTY-269 part c). *Why:* builders are the only ones who feel a wait as it happens.
3. **Measure:** this page is refreshed at every phase retro, with dated numbers (retro template section "Bottlenecks"). *Why:* a bottleneck you cannot see is the one that hurts.
4. **Fix:** each bottleneck found gets a ticket before the next phase starts, and the largest one is worked first. *Why:* fixing a non-constraint feels productive and moves nothing.
5. **Decide in batches:** the Commander gets one list of decisions (ACTION NEEDED), never a drip of questions. *Why:* a person is the slowest step in the system; spend that step once.

## What limits speed, in order of impact

| # | Bottleneck | Evidence (2026-12-09) | Fix | Ticket |
|---|---|---|---|---|
| 1 | **Claude plan usage is the real ceiling.** Parallel builders and Opus reviews spend it; extra usage is off ($0 budget). | Max plan: weekly limit 47% used 1.7 days into the week (resets 2026-12-15). A straight-line projection reaches 100% around 2026-12-11 evening UTC. 5-hour window 57% used. | Spend less per PR: cold-start cut, risk-tiered review, self-review so fewer fix rounds. Pace builds by usage, not only by the builder cap. | SLTY-269, 265, 264 |
| 2 | **GitHub Actions minutes** (private repo, free tier). If they run out, CI stops and the merge gate holds every PR. | 200 CI runs since Dec 7 took 467 minutes (upper bound: includes queue time); 107 runs and 377 minutes on Dec 9 alone; 20 cancelled, 14 failed. The free tier is 2,000 minutes a month (confirm under Settings, Billing: the Mac's token cannot read billing). At Dec 9's pace that is about 5 days. | Shorter runs (parallel tests), fewer runs (push once per round, affected tests only), and a quota tracker that holds new builds near the limit. | SLTY-270, 267, new ticket |
| 3 | **One Mac, oversubscribed.** Builders, reviews and checks share 8 cores. | Load average 19 to 23 on 8 cores; 14 `check.sh` processes at once. Parallel tests alone would make this worse. | A machine-wide limit on concurrent checks plus a per-run job cap. | SLTY-270 (acceptance criteria extended) |
| 4 | **Waiting for the Commander.** Safety files are risky paths, so most Factory PRs cannot auto-merge. | 68 PRs merged since Dec 8: median 29 minutes from open to merge, 90th percentile 4.8 hours, and 12 took over 2 hours. The long ones are most likely the risky PRs awaiting a human merge (not broken out per PR). | A Commander-set merge rule for PRs that are green and approved on their exact head (decided by the Commander per sprint; no agent assumes it), a lighter review tier for docs and tests, and one batched list of decisions (ACTION NEEDED) instead of drip questions. | SLTY-265 |
| 5 | **Fix rounds.** Each costs a build, a CI run and a review. | Of the last 12 merged PRs, 7 were approved in round 1 and 5 needed round 2; none needed round 3. | Builder self-review against the acceptance criteria before the PR opens; all findings in round 1. | SLTY-264, 265 |
| 6 | **Builder cold start.** Each builder searches the repo for its scripts and re-reads the design doc. | Before (to 2026-12-15): median 13 tool calls and 84 seconds before the first edit (30 edited runs); 23 calls per run (p75 32). After shared context (2026-12-16..21, 17 runs, 6 edited): 9 calls and 130 seconds before the first edit, 11 calls per run, first-request tokens 15.6k to 13.6k. Fewer calls, but slower to the first edit. Other roles: `playbook/design/shared-context.md` goal table. | Built: preloaded procedure, generated code map, compiled brief, one-call start (GH-180). Next: find the slow step before the first edit (GH-297). | GH-180, GH-233, GH-297 |
| 7 | **One hot file serializes work.** | 13 open tickets titled `Guard:` target `scripts/agent-guard.sh`, one file, so they queue instead of running in parallel. | Split the guard into modules; dispatch never runs two builders on overlapping files. | SLTY-261, 266 |
| 8 | **Serial test suite.** | CI takes 326 to 358 seconds; step 6 runs 52 test files one after another (55 on main on Dec 9 evening). | Run them in parallel with a bounded job count. | SLTY-270 |
| 9 | **The orchestrator session's own overhead.** | Before any work, tool definitions and server instructions took about 68k tokens (17% of the window) in this session, and it has already compacted once. | Scope connectors per project (only GitHub and Notion for Factory sessions); keep state in a file, not in the conversation. | SLTY-200 (STATUS.md) |
| 10 | **Interrupted builds restart from zero.** | The OPS-254 and OPS-256 builders were interrupted on Dec 9 and resumed by re-briefing them by hand. | Builder lease and automatic resume. | SLTY-271 |
| 11 | **Stale worktrees.** | 47 finished worktrees removed by hand on Dec 9; 27 entries remain in `git worktree list` (including the main checkout). | `worktree-gc.sh`. | SLTY-272 |
| 12 | **The v1 exit criteria gate on everything in the milestone.** | The "Factory v1 ready" milestone says every ticket in it must be Done. It holds 7 speed and docs tickets added after the cut line, plus SLTY-247, a log issue its own config says to never close. the old tracker showed 51.7% (counts 20 already-finished tickets); of the 14 cut-line tickets (13 plus the drill) only 2 are Done. | Keep the milestone to the cut line plus the drill, and put the speed work in its own milestone that runs in parallel; take the never-closed log issue out. Commander's call. | none yet |

## Build setup change, 2026-12-09: build directly in Claude Code

Commander order: stop the local Breacher builder fleet and build Factory v1 directly in one Claude Code session, one worktree per change, then improve the build setup itself (the local setup was the brake). What changed and why:

- **Builders paused, Sentinel kept.** A local fleet of builders plus their `check.sh` runs put the load average at 29 on 8 cores (25 guard tests at once). One session builds, so there is nothing to oversubscribe; Sentinel stays as one read-only reviewer per PR because the merge rule needs a verdict on the exact head.
- **CI is the full check.** Locally run only the tests for the changed files; CI runs everything. Trade-off: lint-only failures (shellcheck is not installed on the Mac) show up in CI as one-line follow-up commits. Cheaper than a 12-minute local suite.
- **Slots and a parallel runner (SLTY-270, merged as #105 on 2026-12-10).** `scripts/with-check-slot.sh` caps concurrent `check.sh` runs machine-wide (`CHECK_SLOTS`, default 3) and `scripts/run-script-tests.sh` runs the test files with a bounded pool. The slowest single test file (`agent-guard.test.sh`, over 10 minutes under load) is the floor on suite time; splitting that file is the next lever.
- **Affected tests only (GH-178).** `bash scripts/check.sh --changed origin/main` runs every lint step plus only the script tests whose paths the diff touches (the map is `ops/test-map.tsv`; add a one-line row per new test, `tests/test-map.test.sh` names the missing one). Fail closed: an unmapped path, a change to `check.sh`, the runner, the map or `.github/`, or an unreadable diff runs everything. CI (`scripts/ci-check.sh`) does this on a low-risk pull request and runs the full suite on main and on any PR that `risk-check.sh` calls risky. Most Factory PRs touch a risky path, so CI mostly runs the full suite; the local flag is the everyday saving. Sharding `agent-guard.test.sh` into its own CI job is the next lever for the full run.
- **Prototype, measure, keep or revert.** Each setup improvement is a ticket with a before and after number in its PR body.

## Keep it simple: declutter

Commander order 2026-12-09: don't be afraid to declutter the Factory when something does not serve its plan, goals and aim; good builds are as simple as possible. The test for every file, script, test, skill and ticket: *does it serve the plan?* If not, remove it. *Why it belongs on this page:* clutter is a bottleneck. Each piece costs CI minutes, test time, review attention and builder tokens on every cold start.

First read-only audit, 2026-12-09:

- **Scripts:** none of the root, skill and hook scripts is unreferenced outside itself and its tests, so there is no orphan code to cut.
- **Deprecated alias skills** `skills/sitrep` and `skills/stand-down`: removal is SLTY-75, already in the milestone.
- **Biggest always-read pages:** `skills/dispatch/SKILL.md` (about 2,900 words) and `playbook/patterns/modes.md` (about 2,200). Trim by progressive disclosure (SLTY-155, SLTY-269 part c), not by deleting rules.
- **Tests:** 55 files (Dec 9 evening) make up most of CI. Make them cheaper first (SLTY-270, SLTY-267); cut a test only when it protects no behavior.
- **Backlog:** roughly 75 open tickets sit outside the milestone, frozen. One full listing costs about 40k tokens. The Commander decides which to cancel (SLTY-276). **Removals happen at the end, once Factory v1 is done** (Commander order 2026-12-09); the read-only audit above is already done.

## Not measured yet (verify before relying on it)

- **Dispatch schedule.** The README says dispatch runs every 20 minutes, but the app's scheduled-task list on the Mac shows only four finished one-time tasks. It may be a cloud routine (not visible from here). If it does not exist, builds only move when a session drives them.
- **Mac sleep.** A sleeping Mac stops every builder. Not measured; keep it awake and plugged in during runs.
- **GitHub API rate limits.** Tickets are filed fast and each dispatch run reads the queue; the old tracker's free issue cap is why the queue moved to GitHub, so the limit to watch now is the API's, not an issue count.
- **Actions minutes remaining.** Read it in GitHub billing; the number above is an estimate from run history.

## What only the Commander can unblock

- The human tickets on the critical path: SLTY-175 (the old tracker's app sign-ins, no longer needed), SLTY-73 (label rename), SLTY-71 (scheduled tasks to the new command names), and the human steps of the OPS-77 drill.
- Open GitHub billing and read the Actions minutes left; confirm the dispatch schedule exists.
- Trim connectors for Factory sessions in Claude settings.

## Build metrics: design, built after Factory v1

Commander order 2026-12-09: show build metrics inside the Factory, never slow a build, and **build it at the end, once Factory v1 is done.** No code until then. The design only has to stay true to one principle.

**Derive, don't instrument.** A builder never computes a metric, waits on one or knows one exists. Every number is computed afterwards from logs and records that already exist, by a script off the build path. *Why:* instrumentation inside the build is the only way metrics can slow it; reading finished records cannot.

| Layer | Source | Status |
|---|---|---|
| Per dispatch run: duration, tokens, fix rounds, per agent | `dispatch.log` written by `budget.sh log`, summarized by `metrics.sh summary`, mirrored to the dispatch log issue; War Room reads it | live |
| Per session: tool calls by tool, milliseconds | one line at session stop (SLTY-212) to the activity log (SLTY-262) | planned |
| Per build cold start: calls and seconds before the first edit | `agent-metrics.sh` over saved transcripts (GH-180) | live (run by hand on the Mac) |
| Per ticket: time in each stage, first-pass approval rate, review rounds | the issue timeline (state labels) and the signed `[Sentinel] Round n/3` comments (SLTY-268) | design waits for Commander approval |
| CI: minutes and run time against the free quota | `gh run list` (new ticket) | planned |

**Where it shows:** a "Build metrics" panel in War Room (live, Vercel) and a dated snapshot in `STATUS.md` (SLTY-200) for the README and Notion. War Room has no access to local files, so everything it shows travels through a GitHub log issue (GH-188 for dispatch), the same pattern as the dispatch log.

**Cost to build speed:** none on the build path. The only runtime cost is one comment per dispatch run, which already happens; a failed mirror never blocks a build.

**Order when it is time:** (1) SLTY-269 and SLTY-212 produce the per-build and per-session lines, (2) SLTY-268's design doc is approved, (3) War Room panel. Until then the numbers on this page are the manual version.

## Refresh protocol

Run at each phase retro and replace the evidence column with dated numbers.

- Usage: the app's usage card (5-hour and weekly windows).
- CI: `gh run list -R saltylvn/factory --limit 200 --json createdAt,updatedAt,conclusion`, then add up minutes and count cancelled and failed.
- Merge wait: `gh pr list -R saltylvn/factory --state merged --json createdAt,mergedAt`, then the median and the 90th percentile of open-to-merge time.
- Review rounds: count reviews starting `[Sentinel] Round` per merged PR.
- Load: `sysctl -n vm.loadavg` and the number of running `scripts/check.sh` processes.
- Cold start: `bash scripts/agent-metrics.sh --since <last refresh date>` on the Mac (subagent transcripts live there), per agent type.
