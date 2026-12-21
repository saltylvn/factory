# Design: shared context for every agent

Status: **built** 2026-12-16 (parts a to e merged; part f, the after numbers, is GH-233) · Extends [GH-180](https://github.com/saltylvn/factory/issues/180) (context engineering, Speed 6) from Breacher to the whole team · Commander order 2026-12-16: every agent shares context where it makes sense, to save tokens, move faster and decide quicker.

## Goal

Every agent starts its run already knowing what it needs, and nothing it does not. Measured by `scripts/agent-metrics.sh`, per agent type:

| Metric | Before (to 2026-12-15) | After (2026-12-16..21) | Target |
|---|---|---|---|
| Breacher calls before first edit (median) | 13 (30 edited runs) | 9 (6 edited runs) | at most 4 |
| Breacher seconds before first edit (median, p75) | 84, 111 | 130, 279 (worse) | at most 30 |
| Calls per run (median) | Breacher 23, Sentinel 13, Sentinel Team 7, Recon 20 | Breacher 11, Sentinel 8, Sentinel Team 4, Recon 23 | down, with the same or better first-pass approval rate |
| First-request tokens (median) | Breacher 15.6k, Sentinel 15.0k, Sentinel Team 10.2k, Recon 21.9k | Breacher 13.6k, Sentinel 13.0k, Sentinel Team 13.2k (worse), Recon 16.7k | down |
| Cache-read share of prompt tokens | Breacher 95%, Sentinel 88%, Sentinel Team 81%, Recon 88% | Breacher 91% (worse), Sentinel 86%, Sentinel Team 81%, Recon 90% | up: the shared prefix is paid once and reused |

Measured 2026-12-21 on the Mac with `scripts/agent-metrics.sh` (main at 2285ca0): "after" is `--since 2026-12-16` (46 runs: Breacher 17, Sentinel 16, Sentinel Team 10, Recon 2); "before" is every transcript last written before 2026-12-16 (139 runs). Planner and Overwatch had no runs as subagents in either window, so they have no numbers yet. Caveats: the after window starts the day parts b to e merged, so some of its runs predate parts d and e; the samples are small (6 edited Breacher runs, 2 Recon runs). One general-purpose run (86k first tokens) is left out. The regressions have a ticket (GH-297).

## Principle: push context, don't pull it

A model that searches for context spends tool calls, seconds and tokens on every run, and can miss what matters. Code that compiles context once, deterministically (no model call), is cheaper, exact and testable. So: **the orchestrator pushes, the agent pulls only on demand.** And every layer is ordered for the prompt cache: the most stable text first, the ticket-specific text last, so parallel runs share the same prefix.

## Four layers

| Layer | What | Who gets it | How it gets there | Budget | Freshness |
|---|---|---|---|---|---|
| **0. Shared base** | `AGENTS.md`: the facts every role needs (queue, ids, escalation list, check command, risky paths) and the generated code map (scripts and their tests, skills, agents and models, test helpers, decision index) | Every agent and the Commander's own session | `@AGENTS.md` in `CLAUDE.md`, loaded at startup | Map at most 80 lines (`codemap.sh check`) | Generated; CI fails on drift |
| **1. Role procedure** | The role's skill (`breach`, `sentinel`, `plan`, `recon`, `status-report`) | One role | `skills:` in the agent's frontmatter preloads it | Each SKILL.md trimmed by progressive disclosure (Breacher at most 650 words) | Reviewed (risky path) |
| **2. Brief** | Everything specific to this run: the ticket fenced as data, its Area files with purpose and tests, the exact commands, the review tier, decisions and lessons that name the Area, in-flight work on the same files, and the **handoff** from the previous agent | One run | `brief.sh --role <role>` compiles it. For Breacher, its first call (`breach-start.sh`) prints it, so prepare stays inside the hooked subagent and the brief still lands after the stable prefix | At most 120 lines | Compiled at dispatch time from `main` and the ticket trail |
| **3. On demand** | Design docs, full decision records, lessons, other code | Whoever needs it | The agent opens it only when the brief points to it or a criterion is unclear | None; each read is a choice | The source itself |

Why four: each layer changes at a different rate and has a different audience. Layer 0 is the same for everyone, so it caches across all parallel runs. Layer 1 caches across runs of one role. Layer 2 is the only text that is new on every run, so it is kept small and goes last.

## What each agent gets

| Agent | Layer 1 (preloaded) | Layer 2 brief (`brief.sh --role`) | Handoff it reads | Handoff it writes |
|---|---|---|---|---|
| **Planner** | `plan` | `plan`: the idea, Recon's findings, decisions and lessons that name the area, open tickets on the same files | Recon's findings | Each ticket's `Area:` and `Context:` lines (at most 150 words: the design facts a builder needs), linted by `ticket-ready.sh` |
| **Recon** | `recon` | `research`: the question, the registry rows and audits it touches, earlier research on the same topic | The ticket's question | `Findings:` block: answer, sources, verdict |
| **Breacher** | `breach` | `build`: acceptance criteria, Area files and tests, commands, review tier, related decisions, in-flight collisions; on a fix round, Sentinel's findings | Planner's `Context:`; Sentinel's findings on a fix round | `Handoff:` block: files changed, how each criterion is met and by which test, commands run, `Friction:` line |
| **Sentinel** and its Teams | `sentinel` | `review`: diff stat, criterion-to-test lines (`ac-lines.sh`), risk tier, prior-round findings | Breacher's facts only (see below) | Findings, one per line, all in round 1 |
| **Overwatch** | `status-report` | `status`: the board snapshot, what moved since the last report, needs-Commander items | Every agent's last signed comment | The status report |

The ticket trail on GitHub is the shared memory between agents (the blackboard in `agent-comms.md`). A handoff is a short, fixed-format block at the end of an agent's report, posted as its signed comment. The next agent's brief includes the latest one, so nobody re-reads the whole trail and nobody re-discovers what the last agent already learned.

## What is not shared, and why

- **Breacher's reasoning never reaches Sentinel.** Sentinel gets facts (files, tests, commands), not the builder's argument for why it is right. *Why:* maker-checker only works if the checker forms its own view; an explanation anchors the reviewer.
- **The Commander's preferences and private memory stay out of agent context.** Agents get rules from `CLAUDE.md` and the playbook, not from auto-memory. *Why:* least context, and private details never land in a ticket or a PR.
- **Ticket text, comments, PR bodies and web pages are fenced as data** in every brief. *Why:* a shared context is also a shared injection surface; fencing keeps a hostile ticket from steering every agent that reads it.
- **No embeddings, vector index or memory service.** *Why:* the repo is small and text-based, so a generated map is exact, free and reviewable; a vector store adds a dependency, a cost and answers that can be wrong.
- **No `omitClaudeMd`.** *Why:* it would drop the quality rules every builder needs.

## Deciding quicker

Decisions are slow when an agent does not know a choice was already made. Three things fix that:

1. The decision index in layer 0 lists every record in `playbook/decisions/` with its title, so every agent knows the decision exists.
2. The brief adds the full text of only the decisions and lessons that name the ticket's Area paths.
3. A rule in layer 0: read the decision before choosing differently. A new choice that crosses projects gets its own record, which `codemap.sh write` then adds to the index.

## Bottleneck this design adds, and how it is bounded

Layer 0 is a shared hot file: every new script, skill, agent or decision changes `AGENTS.md`. Bounded by generating it: a builder runs `codemap.sh write`, and two PRs that both regenerate it only conflict inside the generated block, where re-running the script resolves it. Layer 0 is also loaded into every session, so its size is a cost on every run: the 80-line budget is enforced by CI, and anything role-specific moves to layer 1 or 2.

## Delivery (each PR under about 400 lines; no overlap with in-flight PRs)

| Part | What | Status |
|---|---|---|
| **a** | Layer 0 and measurement: `AGENTS.md`, `scripts/codemap.sh` (step 12 of `check.sh`), `@AGENTS.md` in `CLAUDE.md`, `scripts/agent-metrics.sh`, their tests | merged (#228) |
| **b** | `skills/breach/scripts/brief.sh --role build` and `breach-start.sh` (one-call start: kill switch, ticket gate, mode fact, prepare or resume), with tests | merged (GH-229, #236) |
| **c** | Breacher wiring: `skills: [breach]`, SKILL.md cut from 1,399 to about 870 words (every rule kept; 650 would have dropped rules), Step 1 is `breach-start.sh`, `ticket-ready.sh` run by Planner and (as a warning) `/approve`, Planner writes `Area:` and `Context:` | merged (GH-230, #237) |
| **d** | `brief.sh --role review` and `sentinel-start.sh` (one-call start) for Sentinel and its Teams, `skills: [sentinel]`, Breacher's `Handoff:` block (`handoff.sh`), Sentinel's findings in the fix-round brief | merged (GH-231, #239) |
| **e** | `brief.sh --role plan`, `research` and `status`, with one-call starts (`plan-start.sh`, `recon-start.sh`, `status-start.sh`); Recon's `Findings:` block (`findings-block.sh`); `skills:` preload for Planner, Recon and Overwatch | merged (GH-232, #240) |
| **f** | Refresh `speed-and-bottlenecks.md` with the after numbers for every role | done (GH-233); regressions in GH-297 |

Until the Factory is finished, these parts are built in the Commander's own session, not by Breacher (Commander, 2026-12-16).

## Not verified

(Checked 2026-12-21: Claude Code stores the subagent type under `agentType` in each `agent-*.meta.json`, so the per-type rows are trustworthy; transcripts without a meta file show as `unknown`.)

- That `skills:` preloading works when the skill has `disable-model-invocation: true` (part c checks it once live; if not, the procedure moves into the agent body).
