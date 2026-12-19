# The Factory: Build Plan

Status: **v1 shipped 2026-12-11 as built and locally verified.** The three proofs (drill, cutover, one strict-mode PR) are v2.0, to run after the Actions minutes reset (2026-12-01 of next month, 2027-01-01). Decision 2026-12-09: GitHub is the single system of record, and the work queue moved there in phase 6 (D12).

The Factory is an agentic software system: AI agents run the software lifecycle (plan, approve, build, review, merge) on all my repos while I keep the decisions. This page is the whole build plan at a senior level: why it exists, how it is designed, what is left, in what order, what could break it, and how I will know it works. Source of truth: this repo (`saltylvn/factory`). The work queue is GitHub Issues in this repo (one label per state, one per project), moved there in phase 6.

The same plan lives in Notion ("The Factory: Build Plan"). When they differ, this file is the one that went through review.

Related: [decision record: v1 architecture](decisions/2026-12-09-factory-v1-architecture.md), [speed and bottlenecks](patterns/speed-and-bottlenecks.md), [lessons](lessons.md).

## 1. The 30-second version

- The Factory turns a ticket into a reviewed, tested, merged pull request, with agents doing the work and tested scripts making every approve and merge decision.
- The pipeline works today. What v2.0 switches on is the **trust layer**: every agent acts under its own identity, every claim is checked against that identity, and GitHub re-checks who did what. All of it is built and tested; none of it is switched on yet.
- v1 ships as **built and locally verified** (decided 2026-12-11, option D): every piece is built, reviewed and tested by `scripts/check.sh`. It is not yet *proven*. v2.0 is done when the trust layer is switched on, an end-to-end drill trips every boundary on purpose, and one pull request passes in strict mode; those need GitHub's servers, which are out of free minutes until the reset.
- The work queue is GitHub Issues and labels, so the whole pipeline (tickets, agents, PRs, reviews, merges) is visible in one place under each agent's own identity.

## 2. The value: what this brings a software engineer

| Value | What it means in practice |
| --- | --- |
| Leverage | I decide what and why; agents do the how in parallel. More ships per hour of my attention, which is the scarce resource. |
| A quality floor that does not depend on how fresh I am | Every change gets tests first, an independent review against its acceptance criteria, and CI. Rework loops are bounded at 3 rounds. |
| Trust I can prove, not just claim | Every agent action passes a guard, every role has its own identity, and every decision leaves an audit record. These are the change-management controls regulated teams need, built on free tiers. |
| Maintenance at scale | One system keeps all my repos healthy (fixes, upgrades, docs drift) instead of each repo depending on me remembering it. |
| Career proof | A working, senior-level system: orchestrator-worker, policy as code, maker-checker, least privilege, fail closed, observability. The habits it enforces become my habits. |

The honest side: the controls have overhead (CI runs 8 to 10 minutes, so the job limit is now 15, the local builder fleet overloaded the Mac, the earlier tracker's free-plan issue limit refused new tickets, which is why the queue moved). So far the Factory has spent most of its effort protecting itself. The value is real when product work flows through it faster and safer than I would build it by hand.

## 3. Goals and Not Doing

Goals:

- Plan to merge on real repos with me deciding and agents executing, safely and in parallel.
- Every claim checkable: who built, who reviewed, who merged, against identities GitHub issued.
- Full transparency: one place (GitHub) shows how the agents orchestrate the work, from ticket to merge.
- Bounded autonomy: caps, a kill switch, fail closed when facts are missing.
- Zero-dollar budget: free tiers only, with usage tracked before limits hit.

Not doing:

- No auto-merge of risky paths, ever. Risky changes always come to me.
- No paid services or paid GitHub features (rulesets, larger runners).
- No new Factory features outside the v1 milestone until v1 is done.
- No agent edits to the main checkout, the kill switch or the gate settings.

Standing rules for 2027 (approved by the Commander, 2026-12-11):

- **One question for every ticket:** does this make a product ticket ship faster or safer? If not, it is cut.
- **Main is frozen until the reset (2027-01-01):** docs only; no change to the guard, the gate, dispatch or the token scripts, so the pre-staged Sentinel approvals stay valid and v1.0 stays the thing shown.
- **Subtract before adding:** the ticket queue was decluttered on 2026-12-11 (34 cancelled, 30 kept, all in the v2.0 milestone); the code and docs part of the declutter (GH-185) runs after the v2.0 proofs and before any new feature. One in, one out: a new script, skill or agent replaces or removes one.
- **CI is the one check:** `bash scripts/check.sh` locally before every push; the full suite on main.

## 4. Architecture (one picture)

```mermaid
flowchart LR
  YOU(("You<br/>decide"))
  PL["Planner · Opus<br/>design doc + tickets"]
  TP{{"Work queue<br/>GitHub Issues + labels"}}
  DS{{"Dispatch<br/>route.sh decides"}}
  BU["Builder · Sonnet<br/>one PR per ticket"]
  GH[("GitHub<br/>PR + CI")]
  SE["Sentinel · Opus<br/>review, max 3 rounds"]
  MG{{"Merge gate<br/>built, switched off"}}
  MAIN[("main")]
  YOU --> PL --> TP --> DS --> BU --> GH --> SE --> MG --> MAIN
  YOU -->|"merges today"| MAIN
  subgraph TRUST["Trust layer"]
    GD["Guard hook<br/>every tool call"]
    ID["Identity per role<br/>legacy mode"]
    AT["Attest job on GitHub<br/>report-only"]
    KS["Kill switch + daily caps"]
  end
  GD -.-> BU
  ID -.-> MG
  AT -.-> MG
  KS -.-> DS
```

- **Shape:** orchestrator-worker. Dispatch is tested code that turns the board into actions; workers are subagents with a fresh context per ticket and one git worktree each.
- **Models by stage:** Opus for judgment (plan, review), Sonnet for builds and checks, Haiku for research and status reports.
- **Trust layer:** the guard enforces least privilege at the tool boundary; one GitHub App per role (builder, sentinel, merger) gives every action an issued identity; the attest job runs on GitHub's servers so the party that benefits never checks itself.
- **Work queue:** GitHub Issues with state labels (D12, Appendix A, decision record 2026-12-10).

Principles, named (each explained in the decision that applies it): policy as code (D2), maker-checker and separation of duties (D3, D4), least privilege (D5), fail closed (D7), bounded loops (D3, D14), human on the loop (D8), one system of record (D12), no bottlenecks, ever (D14). Simple builds win: anything that does not serve the plan is cut, through a PR that is easy to reverse.

## 5. Key decisions and why it was built this way

Every decision is judged against the same four constraints: **one engineer**, **a zero-dollar budget**, **one Mac**, and **agents that act on their own**. A choice wins when it holds under all four, has a cheap way back if it proves wrong, and stays valid when the models change.

The strategic bet behind all of them: trust the boundaries, not the agents. Models improve and change every month; identities, gates, tests and the audit trail stay valid through every upgrade, so the investment does not go stale.

### D1. Orchestrator-worker: one dispatcher, many short-lived workers

- Alternatives: a swarm of agents that talk to each other; one long-running agent that does everything.
- Why: one place decides, so every action is traceable to one tested script. Each worker gets a fresh context and one ticket, so a bad run cannot poison the next and context never fills up. Swarms are hard to bound, test and audit; a single long agent drifts as its context grows.
- Trade-off accepted: the dispatcher is a single point of coordination, so it has to stay small and heavily tested.
- Revisit when: workers run on more than one machine.

### D2. Policy as code: tested scripts decide approve and merge

- Alternatives: a model reviews and decides; I approve every step by hand.
- Why: a gate must give the same answer for the same input, and that answer must be provable by a test. Models are strong at building and reviewing but are not predictable enough to be the final authority. Approving everything by hand would make me the bottleneck the Factory exists to remove.
- Trade-off accepted: more code to maintain (the gate and its tests) instead of one prompt.
- Revisit when: never for merge decisions. How deep a review goes can shift to models as evals prove them.

### D3. Maker-checker across models: Sonnet builds, Opus reviews, at most 3 rounds

- Alternatives: the builder reviews itself; the same model reviews; only human review.
- Why: a reviewer that did not write the code catches what the author is blind to, and a different, stronger model widens that gap. Review only reads, so it is the cheaper place to spend the stronger model; building is the token-heavy step, so it runs on Sonnet. Capping at 3 rounds bounds the cost and turns a stuck loop into a hold for me.
- Trade-off accepted: Opus reviews cost more per call than Sonnet would.
- Revisit when: evals show a cheaper reviewer matches Opus on risky paths.

### D4. One identity per role (a GitHub App each)

- Alternatives: one shared bot account; agents act through my account.
- Why: separation of duties only means something if the system of record can tell the roles apart. Apps are free, their tokens expire within an hour, and each carries only its role's permissions. Through my account, every agent action would look like mine and none could be audited.
- Trade-off accepted: more keys to manage and a one-time setup per role.
- Revisit when: never; it is the foundation the trust layer stands on.

### D5. Enforce at the tool boundary: guard hook plus short-lived, scoped tokens

- Alternatives: rules written in prompts only; a container or VM per agent.
- Why: a prompt can be ignored or overridden by injected text; a hook that runs on every tool call cannot. Containers are a stronger wall, but they cost setup time and don't fit a free, single-Mac setup. Scoped tokens minted from a scrubbed environment give most of that protection for little cost, because an agent cannot do what its token does not allow.
- Trade-off accepted: the guard is a deny-list, so new bypasses keep surfacing; the token scopes are the real boundary.
- Revisit when: builds move off the Mac, or a guard bypass causes real damage.

### D6. Verification runs on GitHub's servers (the attest job)

- Alternatives: trust the local scripts' own report of who did what.
- Why: the party that benefits from a check must not run it. A GitHub Action re-reads authorship outside the agents' reach, at no cost on the current plan.
- Trade-off accepted: it spends Actions minutes on every PR.
- Revisit when: Actions minutes become the constraint (risk 3).

### D7. Fail closed, and switch the trust layer on in one cutover

- Alternatives: switch each control on as it lands; fail open to keep work moving.
- Why: a half-on trust layer gives false confidence, which is worse than none. One cutover, proven by a real strict-mode PR, makes "on" a fact. A test blocks strict identity while the attest job is still report-only, so the switches cannot drift apart. Failing closed costs some held runs; failing open would cost trust.
- Trade-off accepted: the protection arrives all at once, later, rather than piece by piece.
- Revisit when: never for identity checks.

### D8. Auto-merge stays off until after the cutover

- Alternatives: auto-merge low-risk changes now.
- Why: auto-merge is only as safe as the identities behind it, and those are not proven yet. Until they are, every merge is mine.
- Trade-off accepted: I am the merge bottleneck for now.
- Revisit when: the strict-mode proof PR passes; then low-risk paths only.

### D9. Build v1 directly in Claude Code, not through the local builder fleet

- Alternatives: keep the fleet running and let it build its own trust layer.
- Why: the fleet overloaded the Mac (load 29 on 8 cores), and for infrastructure work its coordination cost more than it saved. Building directly, with one Sentinel review per PR, finished more tickets in one evening than the fleet did in a day. It also avoids a system building its own safety controls. Autonomy is still proven, by the drill.
- Trade-off accepted: v1 itself is not proof that the Factory works on its own; the drill and the first strict-mode PR carry that proof.
- Revisit when: v1 is done; product work goes back through the Factory.

### D10. One worktree per ticket; nothing reaches main except through a PR

- Alternatives: branches in one shared checkout; agents push to main.
- Why: parallel builds without collisions, and every change passes CI, review and the gate. Branches take main by merging it in, never by rebasing, so pushed history is never rewritten and reviews stay tied to real commits.
- Trade-off accepted: disk space and worktree cleanup (SLTY-272).
- Revisit when: never.

### D11. Bash scripts with tests, not a separate service

- Alternatives: a Node or TypeScript service; a hosted workflow engine.
- Why: the Factory lives where Claude Code lives: hooks, skills and gates are shell commands. Bash needs no build step, no dependencies and no server, and runs on the Mac and the CI runner alike (bash 3.2 compatible). Quality comes from more than 55 test files, shellcheck and negative controls, which run new tests against the old code to prove they catch the bug.
- Trade-off accepted: bash is easy to get subtly wrong (signals, races, quoting), so it needs more tests than a typed language would.
- Revisit when: one piece of logic outgrows what bash expresses clearly; that piece moves to TypeScript behind the same command.

### D12. GitHub is the single system of record; Linear is dropped

- Alternatives: keep Linear as the work queue; keep Linear behind a swappable tracker port.
- Why: the goal is transparency into how the agents orchestrate the pipeline. On GitHub, the issue, the PR, CI, the Sentinel review and the merge sit on one timeline, each under its agent's own App identity, which already exists. Linear needed a second identity system (an app per role, its own token script) and hit its free issue limit; GitHub has no issue limit on the free plan. Removing a component beats adding an adapter: the simplest design that meets the need wins.
- Trade-off accepted: Linear's faster UI and cycles; a migration of 3 to 4 PRs (Appendix A). The dispatch logic still talks to the queue through one small interface, so a future tool remains an adapter, not a rewrite.
- Revisit when: other people join and need a richer planning tool than GitHub Projects.

### D13. Free tiers only, every limit tracked

- Alternatives: paid runners, paid Linear, paid GitHub rulesets.
- Why: the budget is zero. That turns every limit (Actions minutes, Linear issues, AI usage) into a tracked constraint with a hold before it is hit. It also proves the controls can be built without enterprise tooling.
- Trade-off accepted: some controls are weaker or slower than paid features would make them.
- Revisit when: the budget changes (my decision).

### D14. Capacity is bounded on purpose (no bottlenecks, ever)

- Alternatives: run as many checks and builds as get started.
- Why: on one Mac, unbounded parallel work slows every job at once. Check slots shared across the whole machine, daily caps, and a rule that every phase names and fixes its slowest step keep throughput steady instead of spiky.
- Trade-off accepted: a job sometimes waits for a slot.
- Revisit when: work runs on more than one machine.

## 6. Where it stands

| Area | State (as of 2026-12-11) |
| --- | --- |
| Milestones | "Factory v1 ready" closed 2026-12-11 with the [v1.0 Release](https://github.com/saltylvn/factory/releases/tag/v1.0). "v2.0" holds the proofs: GH-144 (drill), GH-210 (#219, Sentinel-approved Round 2/3), GH-213, and the drill throwaways GH-214 and GH-216. The order for the day is runbook R5 in [runbooks.md](runbooks.md) |
| Switches on main | Identity mode legacy, attest job report-only, merge gate off |
| GitHub Actions | **Out of free minutes on 2026-12-11**: jobs fail in about 3 seconds with a billing message. The spending limit stays at $0 by the Commander's choice, so CI is paused until the reset. Nothing merges on green CI until then; the drill (#211/#212), the cutover and the strict-mode proof PR all need the attest job, which runs only on GitHub |

Live PR and ticket status: the GitHub milestone, the queue (open issues in the queue repo) and the pull request list. This page holds the plan, not the daily status.

## 7. The plan, phase by phase

| Phase | Delivers | Tickets | Done when | Status |
| --- | --- | --- | --- | --- |
| 0. Foundation | Pipeline, dispatch with caps and modes, kill switch, decision records, agent roster, builder App, five Linear apps | about 90 | Shipped | Done |
| 1. Trust layer | Guard against env tampering, actor verifier, attest job, gate wiring, builder commits as its App | 254, 182, 183, 179, 167 | All merged | 182, 183, 179, 254 done, plus the guard follow-up (#114: nested braces, interpreters, `read`/`let`/arithmetic, comment continuations) and gate hardening (#115); 167 (#75, builder commits as the App) merged last as dce7862 |
| 2. Prove the identities | First live token per GitHub App role, real App ids in the registry | 175 (GitHub side only), registry ids PR | Each role's token works and its id matches the registry | Registry ids merged (#112: logins, user ids, App ids). The guard is hardened (#114), so token minting is unblocked. No bespoke minter: each role's first live token is minted by its real caller (builder in the drill's first PR, merger in the strict-mode proof PR, sentinel once `review.sh` exists), and a wrong App id fails closed. `skills/sentinel/scripts/review.sh` (SLTY-179 criterion 1, found missing on 2026-12-10) is built: Sentinel posts each verdict as its App, on the commit it reviewed, and the guard blocks raw `gh pr review` for every role. From that merge the legacy gate no longer sees new verdicts (it reads the shared account), which is safe because the gate stays off until the cutover sets strict. Sentinel is proven: on 2026-12-10 its App posted the review of #127 through `review.sh` (user id 367144694, as in `ops/identities.tsv`). Still open: the first live token for the builder and the merger |
| 3. Harden and rename | Close the gaps reviews found. A one-page threat model (a compromised agent, a prompt-injected ticket, a stolen key, a forged review), each threat mapped to its control and test. Runbooks: key rotation every 90 days and replacement in under 15 minutes; reverting a bad merge; rebuilding after losing the Mac. Alerts for four events only: main CI red, a hold that needs me, a free-tier limit near, the kill switch on. The repo name is `the-factory` everywhere (renamed back to `factory` on 2026-12-19) | gate fail-closed fix, registry from remote main, threat model, runbooks, alerts, 277 | The strict gate holds on an empty review list; every threat has a control and a test; the rename has a test | Gate fix (#109), rename (#113), gate hardening (#115), threat model and runbooks (#125) and the guard follow-up (#127) merged. Alerts remain (the channel is my choice) |
| 4. The drill | One throwaway ticket from plan to merge with every boundary tripped on purpose, plus a prompt-injected ticket and one end-to-end revert | 77 (GH-144) | Every item checked off with evidence on the ticket | 10 of 12 items checked on GH-144 (run on local checks and Sentinel approvals during the billing block). Open: "Agent cannot merge" (needs #219 on main) and "Record". Finishes in v2.0 |
| 5. Cutover | Identity strict and attest enforcing, together; then one PR through in strict mode | cutover PR | The strict-mode PR merges and its decision record shows verified actors | After the drill |
| 6. Move the work queue to GitHub | Tickets, states, labels, milestones, settings and the decision log move from Linear to GitHub Issues, labels and the repo; dispatch and the skills read and write GitHub; Linear is switched off (Appendix A) | to be filed in GitHub | One ticket runs from plan to merge with no Linear call, and the issue's labels, comments and PR show every stage | Done 2026-12-11, steps 1 to 7 of Appendix A: design approved 2026-12-10; queue interface and read adapter (#131); settings file in the repo (#133); migration tools (#134); queue write side (#135); the guard fix the switch needed (#136); the switch, where dispatch, skills and agents stop calling Linear (#138); removal of the Linear code, apps, scripts and docs (this PR; the last commit with the Linear code is tagged `linear-adapter-last`). Next: the drill (phase 4), the first run of one ticket from plan to merge on GitHub alone |
| Beside phases 2 to 5: speed lane | Parallel tests and check slots, no builder cold start, automatic resume, worktree cleanup, STATUS.md, the "no bottlenecks" rule in code | 270, 269, 271, 272, 200, 275, 71 | Each ticket's own measure is met | 270 merged; the rest queued |
| After phase 6 | A repo onboarding checklist (registry row, check command, risky paths, App install, CI); an eval run before any agent's model changes, and the Claude Code version pinned to the one the guard was tested on; Claude usage per run in the metrics; speed 1 to 4 (self-review, risk-tiered review, no overlapping builds, affected tests only); Actions-minutes tracking; then the declutter | 212, 264 to 267, 274, 276, 75 | Each has a measure before it starts | Waits, by my order |
| 7. the-war-room (last phase) | The oversight tool: one view of how the agents orchestrate the pipeline, built on GitHub as the single source. Live board of every ticket's stage and which agent holds it; each agent's actions under its App identity; review rounds, holds and escalations with their reasons; the metrics in section 11 (cycle time, CI time, first-pass approvals, Actions minutes, Claude usage); the kill switch state. Read-only: it shows, it never acts. Once it covers their reports, Overwatch and `/status-report` are retired (approved 2026-12-09) | 212, 268 (metrics design) and new GitHub issues | Design approved first; every metric in section 11 shows live from GitHub data; nothing in it can change the pipeline; Overwatch and `/status-report` removed | After phase 6, so it is built once, on GitHub data. Until then: the GitHub Projects board, PR timelines and Actions give the view. Design approved 2026-12-11: [design record](design/war-room-phase-7.md) (slices S1 to S6; S4, the kill switch mirror on GH-189, is in the Factory repo) |

## 8. Critical path

1. #105 green and approved, then merged (done). It gives CI the headroom the guard tests need.
2. #104 with the trimmed guard test matrix, reviewed and merged (done 2026-12-10). No live token was minted before this.
3. Prove the identities (phase 2).
4. The gate hardening PR (done, #109).
5. The rename PR, after the others so it is done once (done, #113).
6. #75 last, because it changes commit authorship.
7. The drill, then the cutover and the strict-mode proof.
8. Move the work queue to GitHub (phase 6).
9. Build the-war-room on GitHub data (phase 7).

Docs (#107) and the speed lane run beside this path and never block it.

## 9. Risk register

Owner: **Me** means a decision or action only I can take; **Factory** means it is built and fixed through PRs.

| # | Risk | Likelihood | Impact | Mitigation | Owner |
| --- | --- | --- | --- | --- | --- |
| 1 | The trust layer is built but not switched on, and the drill can only run in legacy mode, so "ready" would be a claim | Certain until the cutover | High | v1 is not called ready until the cutover and a strict-mode proof PR. A test blocks strict mode while attest is report-only | Factory |
| 2 | The strict gate passes when GitHub returns no reviews (fail open; found in the review of #106). Separately, the gate reads the identity registry from the local checkout | Low | High | Phase 3: require at least one id-verified Sentinel review, and read the registry from remote main. The gate fix merged (#109); reading the registry from remote main is part of it | Factory |
| 3 | GitHub Actions minutes run out. Estimated from the run history on 2026-12-10: about 1,216 minutes used in December (341 CI runs, 10 of them the guard suite; a run now costs about 11 minutes). Against a 2,000-minute monthly allowance (**unverified**) that leaves about 70 runs | High | High: CI stops, nothing merges | Check billing now. Pull SLTY-274 (track minutes, hold builds near the limit) into v1. Cancel-in-progress is already on; run checks locally before pushing; batch fix commits | Me (check billing), then Factory |
| 4 | CI hits its time limit | Medium | High: a timed-out run blocks the merge | Parallel tests (#105), a smaller guard test matrix (#104), and a 15-minute limit (#119, 95dc3e5). Next levers: shard or speed up the guard suite so the limit can come back down (issue #118); split the guard tests (261), run only affected tests (267) | Factory |
| 5 | Linear's free issue limit is reached: follow-ups cannot be filed | Certain | Medium | Solved by phase 6 (GitHub has no issue limit). Until then, follow-ups are written as comments on their parent tickets | Factory |
| 6 | The guard is a deny-list, so new bypasses keep appearing | Medium | Medium | The real boundaries are the scrubbed token scripts and each App's least-privilege scopes. One hardening sweep after the guard is split (278) | Factory |
| 7 | Dispatch still writes to Linear under my login | Certain | Medium: its comments look like mine | Solved by phase 6: dispatch writes to GitHub as an App | Factory |
| 8 | One Mac runs everything | Medium | Medium | Machine-wide check slots (#105); builds run in Claude Code, not a local fleet; the recovery runbook (phase 3) | Factory |
| 9 | The repo rename leaves stale references | Low | Medium | App installs follow the repo id (the first token mint proves it); the rename PR updates every reference and adds a test | Factory |
| 10 | Meta-work keeps outgrowing product work | High | High: the Factory never pays for itself | The backlog stays frozen until v1 is done; the declutter cuts what does not serve "maintain my repos" (36 tickets cancelled 2026-12-09) | Me |

## 10. Decisions

| Decision | Recommended | Why |
| --- | --- | --- |
| Approve the phase 6 design (Appendix A) | Approve before it is built | A data move that changes how every agent works needs a design sign-off |
| Dispatch's GitHub identity after phase 6 | Its own GitHub App with issue and project write only; Overwatch stays read-only | Separation of duties: the reporter stays read-only, and dispatch's actions become checkable |
| Turn the merge gate on at the cutover | Yes, for low-risk paths only, after the strict-mode proof PR | Removes me as the bottleneck for safe changes; risky paths still come to me |
| Actions minutes | Check billing and pick an option on issue #118 (recommended: run the guard suite only when its files change, always on main); pull SLTY-274 into v1 if the allowance is 2,000 minutes (**unverified**) | The current pace runs out mid-month |
| The frozen backlog | Done 2026-12-09: 36 tickets outside the plan cancelled (confidence and calibration, the eval suite, intake, accountability records, Linear-only guard rules and log issues, skills housekeeping). Reversible in Linear | Fewer tickets, less meta-work |
| The Claude plan | Max is temporary while v1 is built; the Factory is designed to run on Pro, so nothing may depend on Max | A permanent Max-only stage would break on the return to Pro |

Also mine to do: confirm and close SLTY-175 once the live identity check passes, and run or supervise the drill (77).

## 11. How I will know it works

| Measure | Target | Now |
| --- | --- | --- |
| Cycle time, plan to merge, for a product ticket | Faster than by hand | After v1 |
| My minutes per merged PR | Falls each month | Not measured yet |
| Sentinel approves in round 1 | Most PRs | Data exists in reviews; not aggregated |
| CI time per push | Under 150 seconds | 256 to 577 seconds (2026-12-09) |
| Tool calls before a builder's first edit | 4 calls, 30 seconds (SLTY-269) | Median 13 calls, 83 seconds (30 runs) |
| Actions minutes per merged PR | Tracked, with a hold near the limit | Not tracked (SLTY-274) |
| Defects found after merge | Recorded and trending down | Not tracked yet |

## 12. Coach notes: the habits that matter most, and the next rung

- **Prove a test catches the bug:** run new tests against the old code (a negative control) before trusting them.
- **Green CI first, then review:** reviews started on red CI wasted rounds.
- **Treat test cost and free-tier limits like production cost:** a doubled test matrix pushed CI past its limit, and Linear's issue limit and Actions minutes surfaced late.
- **Reproduce a failure in the full check, not only alone:** the SIGINT test passes alone and in CI on Linux but fails whenever `scripts/check.sh` runs it on the Mac, because async jobs ignore SIGINT there. Three failures with the same numbers meant environment, not load. Follow-up: make the test pass under the full check on macOS (bash 3.2), as D11 requires.

Next rung: from building controls to measuring outcomes. Service levels for CI time and cycle time, capacity planning for free-tier limits, and fewer, larger tickets. The question for every next ticket: does this make a product ticket ship faster or safer? Full lessons: [lessons.md](lessons.md).

## Appendix A. Phase 6: moving the work queue from Linear to GitHub (done 2026-12-11)

Pattern: **one system of record**, reached through **one small interface** in dispatch, so the queue's tool is an adapter, not a dependency spread across every skill.

What moves where:

| Linear today | GitHub after phase 6 |
| --- | --- |
| Issue | GitHub Issue in `factory`, id `GH-<n>`, one `project:<name>` label per ticket (decision record 2026-12-10) |
| States (Backlog, Todo, In Progress, In Review, Needs Commander, Done) | One `state:` label per open issue, closed for Done and Canceled (GitHub Apps cannot write user-owned Projects boards, so a board is only a view); the names stay the Factory's own vocabulary |
| Labels (agent-ok, human, risk, ...) | GitHub labels with the same names |
| Milestones | GitHub milestones |
| Signed `[Sentinel]` comments | Issue and PR comments by each role's GitHub App, verifiable by user id with no extra apps |
| Factory settings document | A file in the repo (for example `ops/factory-settings.md`), changed only through a PR. Write the repo keys under their current names (`saltylvn/factory`, `saltylvn/the-war-room`); the Linear doc still has the pre-rename key and is not edited, since nothing reads it while the connector is off |
| Decision log issue | Decision records in `playbook/decisions/`, plus a GitHub issue that mirrors them |
| Linear MCP, `linear-token.sh`, five Linear apps | Removed; agents use `gh` with their App token |

How it gets built (one PR each, test first):

1. **Design sign-off** (done 2026-12-10): this appendix becomes a decision record; I approve it before any code.
2. **Queue interface in dispatch** (done, #131; `playbook/patterns/queue-interface.md`): list work, move work, sign a record, read the trail, read settings, with a contract test; Linear keeps working unchanged until the switch.
3. **GitHub adapter** (done, #131 read side, #135 write side): the same contract test passes against GitHub Issues with state labels (with mocked API calls).
4. **Migration script** (done, #134; the 49 open tickets were migrated by the Commander): reads a Linear CSV export (the connector is disconnected; the CSV has no comments or relations, so blockers are linked again by hand), copies open and Backlog tickets to GitHub issues, idempotent (each issue carries its Linear id, so a re-run never duplicates), dry run first. Done and cancelled tickets stay in Linear as a read-only archive, with a CSV snapshot in the repo.
5. **Switch** (done, #138, with the guard fix #136): dispatch, skills, agents and War Room read GitHub; one ticket runs plan to merge with no Linear call.
6. **Remove** (done 2026-12-11, this PR; approved 2026-12-09; not before step 5, so dispatch never runs without a replacement): the Linear MCP servers, `linear-token.sh`, the Linear apps, `settings-audit.sh` and the settings-doc audit, the dispatch-log and decision-log mirrors to Linear, and the log-issue pointers in `ops/dispatch.env` (they point at cancelled issues); close #108. Nothing in Linear is deleted. The current War Room is not extended on Linear data; it is rebuilt in phase 7 on GitHub.

Consider before approving: GitHub API rate limits (5,000 requests an hour per App, enough for this pace), how state labels get set (the Dispatcher App writes them; GitHub Apps cannot use user-owned Projects, so nothing moves items automatically and a board is only a view), and keeping Overwatch read-only.

## Changelog

- 2026-12-11 (button-up): v1.0 Release published on 7ccf3f3; milestone "Factory v1 ready" closed and "v2.0" opened with the proofs. README gets a status block (works today, built and switched off, not proven) and its ticket ids are brought up to date. Runbook R5 (reset day) written so 2027-01-01 is merges and the drill only: #219 already holds a Sentinel approval on its head, and GH-213 is built and reviewed ahead of time. Main stays frozen until then so those reviews do not go stale. Four standing rules for 2027 approved (section 3). Ticket declutter applied the same day: 68 open tickets became 34 (34 cancelled as not planned, each with its reason and reversible; the "Factory speed and cleanup" milestone closed). README trimmed (team chart and vocabulary now live in `design/special-ops-team.md`); the system design page's diagram and component table brought up to v1.0.

- 2026-12-11 (v1 shipped): The Commander chose option D: v1 ships as built and locally verified; the three proofs move to v2.0 after the reset, with the repo staying private and the spending limit at $0. v2.0, in order: fix #213 (a red CI that never ran reads as no CI) and #210 (Breacher merge API route), both found by the drill and both risky-path changes that need a Sentinel review; run the drill (GH-144, #211); the Commander's cutover decision; one strict-mode PR. A gitleaks scan of all 145 commits found 8 hits, all fake test fixtures (`tok-...`, `SECRET-xyz-987`), so a short public window stays a possible later option.
- 2026-12-11 (wrap-up): Risk 3 happened: Actions minutes ran out and the $0 limit stays, so v1 is built but not proven. Left for v1, in order, after the reset: (1) run the drill (GH-144; fixes #210 and #213 first, since a red CI that never ran must read as no CI), (2) the Commander's cutover decision, (3) one strict-mode PR. Until then, work is built on branches and checked with `bash scripts/check.sh`; the Commander allowed one docs merge on local-check evidence.
- 2026-12-11: Phase 6 step 7 (removal): the Linear connector code is gone from the repo (the token script, the settings-doc audit, the Linear identity column in `ops/identities.tsv`, the Linear-only guard rules, the `linear:` skill key, the log-issue pointers now name GitHub issues GH-188, GH-189, GH-190), and `tests/no-linear.test.sh` keeps it out. The last commit with the Linear code is tagged `linear-adapter-last`; bringing Linear back is one adapter plus its contract test (`playbook/patterns/queue-interface.md`). Next: the drill (phase 4).
- 2026-12-10 (close): War Room watched repos renamed in code (the-war-room#45, e98ef2a); there was no Vercel setting for them. The Linear settings doc keeps its pre-rename repo key on purpose: nothing reads it with the connector off, and the phase 6 settings file starts with the current names.
- 2026-12-10 (late): Phase 6 approved by the Commander, with five differences from the draft (decision record `2026-12-10-github-system-of-record.md`): state in labels (Apps cannot write user-owned Projects), one queue repo, ids `GH-<n>`, a CSV-based migration, no project priority. Done by the Commander: Linear connector disconnected; the War Room's `LINEAR_*` Vercel variables removed and redeployed. Built: the queue interface and `queue-github.sh` (read side, not wired). Next: settings file, migration, the Dispatcher App, then the switch and the removal.
- 2026-12-10 (night): Merged #121 (`review.sh`, three Sentinel rounds; round 1 found that a tool taken from the caller's PATH could capture the token) and #127 (guard: quoted command words, path-qualified tools, git's dashed programs, `logs/` as a first operand; `review.sh` runs helpers only with a known bash). The review of #127 was the Sentinel App's first live token. #125 added the threat model and runbooks. The ship scripts no longer pass the token as an argument of `env` (#123). Open limits are issues, not surprises: #124 and #126 (agents share one macOS user, so the Sentinel key belongs off the Mac) and #128. Actions minutes estimated at about 61% used by day 10 (#118).
- 2026-12-10 (evening): Built `skills/sentinel/scripts/review.sh`, the missing half of SLTY-179: the verdict is posted with the Sentinel App's token and bound to the reviewed commit (a push during the review leaves it stale). The guard now blocks raw `gh pr review` for Sentinel too, lets only Sentinel name the script, and no longer lets a path in front of `git` or `gh` (`/usr/bin/git push`) dodge a role rule. Known limit, written down: a script file an agent writes and runs is not seen by the guard, so a compromised builder on the same Mac user could still call the review script.
- 2026-12-09: First full plan, checked against Linear and GitHub, then design-reviewed. Decisions written as D1 to D14 (alternatives, why it was built this way, trade-off, when to revisit). Ten gaps from the review folded into the phases: threat model, prompt injection, key lifecycle, rollback, machine loss, alerting (phase 3); the injected ticket and a revert (phase 4); model upgrades, repo onboarding and Claude usage (after v1). Then: Linear dropped; GitHub becomes the single system of record (D12), the move planned as phase 6 (Appendix A), SLTY-180 and #108 parked. the-war-room added as the last phase (7). 36 frozen tickets cancelled; removing the Linear-only code approved for phase 6 step 6; retiring Overwatch and `/status-report` approved for phase 7.
- 2026-12-10 (later): Merged #112 (registry ids), #113 (rename), #114 (guard follow-up after two Sentinel rounds), #115 (gate hardening), #116 (macOS SIGINT test, closes #111). #119 (CI limit 10 to 15 minutes, 95dc3e5) and #75 (builder commits as `factory-builder-agent[bot]`, dce7862) merged after the CI timeout, a Suggested-reason test and main merges. Issue #118 tracks speeding up the guard suite. Live token proof is folded into the drill and strict-mode proof instead of a new allowlisted minter.
- 2026-12-10: Copied into the repo. Status refreshed (#105, #104, #107 and the gate fix #109 merged; rename in review). Max plan noted as temporary. Added the "run a check the way CI runs it" habit.
