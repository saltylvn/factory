# Decision record: Factory v1 architecture (orchestrator-worker agents, gates as policy as code)

## Date
2026-12-09 · Ticket: SLTY-273 · Exit gate: OPS-77 (end-to-end drill)

## Status
accepted (Commander, 2026-12-09). The "Factory v1 ready" line at the end is set by OPS-77 with its drill evidence.

## Context
The Factory is how I build, maintain and improve every project I own: agents do the software development lifecycle (plan, approve, build, review, merge, done) and I hold the decisions. The design forces:
- **Speed and capacity:** more parallel work than one person or one agent session can do, with fast feedback.
- **Trust:** an agent must never approve or merge its own work, and a model's judgment must never be the last line of defense.
- **$0 budget:** the Claude Code subscription is the only paid tool. GitHub Free has no branch protection or required reviews on private repos, so prevention has to come from credentials and scripts, and detection from GitHub's own servers.
- **One Mac:** builders share 8 cores, so capacity is capped and must be used well.

The system design is in `playbook/system-design.md`; operating rules are in `playbook/patterns/modes.md` and `playbook/patterns/separation-of-duties.md`.

## Options considered
1. **One general agent session does everything.** Simplest. Trade-off: no separation of duties (it can approve its own work), one serial queue, and a context that bloats with every task.
2. **An agent framework (LangGraph, CrewAI) or a hosted workflow engine runs the Factory.** Durable state and fine control. Trade-off: a new service to host and secure, model API spend beyond the subscription, and a rebuild of what Claude Code already provides (tools, hooks, subagents, worktrees).
3. **GitHub-native controls (branch protection, required reviews, a hosted coding agent).** The standard answer. Trade-off: not available for private repos on GitHub Free, or paid.
4. **Claude Code as the agent runtime: an orchestrator with hooked worker subagents, deterministic shell scripts as every gate, Linear as the work queue, one GitHub App per role.** Trade-off: more scripts and tests to maintain, and the capacity of one Mac.

## Decision
Option 4. Agents do the work; tested scripts make every approval and merge decision; every agent action passes a guard hook; every role has its own identity.

## Why, component by component
Status: **live** (on `main`), **in progress** (PR open or building), **planned** (ticket filed).

| Component | Why it makes the Factory better | Status |
|---|---|---|
| **Linear tickets as the work queue** | One board for people and agents; statuses are the SDLC stages, so the queue is the process. Free, with an MCP server agents already use. | live |
| **Orchestrator** (`/dispatch`, every 20 minutes in Express; schedule not yet measured) with `route.sh`, `caps.sh`, `budget.sh` | Routing is tested code, not model judgment: the same snapshot always yields the same actions, and a bad decision is a failing test, not a mystery. | live; parallel actions on different tickets (OPS-61, #76, merged) |
| **Worker subagents, hooked** (Breacher builds, Sentinel reviews, Teams Alpha/Bravo take independent slices) | Parallel work, a fresh focused context per ticket, and the guard hook on every tool call. Express builds run only as hooked subagents (OPS-194). | live |
| **Model per stage** (`ops/factory.json`, drift-checked against `agents/*.md`) | Cost tracks difficulty: Opus where judgment matters (plan, review), Sonnet for builds and review slices, Haiku for research and reports. An agent moves up one model only after failing the same task twice. | live |
| **Worktree per ticket** (`breach-prepare.sh`) | Parallel builds never collide, and the main checkout is never touched. | live |
| **Agent guard** (`scripts/agent-guard.sh`, a PreToolUse hook) | Enforcement sits at the tool boundary, not in prompts: least privilege per role, Breacher writes only in its worktree, no role writes `logs/` or the risky config, only Sentinel posts reviews. It fails closed on anything it cannot read. | live; environment-tampering rules in progress (OPS-254) |
| **Maker-checker review** (Sentinel on Opus plus two Sonnet Teams, at most 3 rounds, all findings in round 1) | An independent check of every PR against its acceptance criteria, quality bar and security. The loop is bounded, so it cannot run forever. | live; risk-tiered review (one Sonnet round for docs and tests) planned (SLTY-265) |
| **Gates as policy as code** (`auto-approve.sh`, `risk-check.sh` with `ops/risky-paths.txt`, `merge-gate.sh`: CI, Sentinel approval on the head, labels, settings and risk, plus the `factory-attest` result in every mode and verified actor ids in strict mode) | Approval and merge are decided by scripts with tests, never by an agent. Risky paths never auto-merge, and changing the risky list is itself risky (risk-based change approval: standard vs normal changes). | live; the merge gate ships off (`MERGE_GATE_ENABLED` unset) until OPS-165 merges, so no role but Sentinel can post PR reviews; it is switched on at the cutover, for low-risk paths only |
| **One identity per role** (GitHub Apps factory-builder-agent, factory-sentinel-agent, factory-merger-agent; one Linear app per role; `ops/identities.tsv`) | Every claim ("Sentinel approved", "the gate merged") can be checked against an actor id GitHub or Linear issued, so no role can pose as another. Short-lived, one-repo tokens limit the blast radius. | builder App live; the gate can verify Sentinel and Merger by App id and merge with the Merger token (OPS-179, merged), but `IDENTITY_MODE=legacy` and the registry has no App ids yet, so it is off; Sentinel does not yet post reviews as its App; Linear identity per agent parked (OPS-180): the Commander dropped Linear on 2026-12-09, and the work queue moves to GitHub Issues and Projects after v1 |
| **Verification by a different party** (`verify-actors.sh`; the `factory-attest` check on GitHub's servers) | The party that benefits never checks itself, and the attest job runs off the agents' machine, standing in for the required status check that GitHub Free lacks. | built (OPS-182, OPS-183, merged), not yet enforcing: `verify-actors.sh` runs only in strict mode, and `factory-attest` is report-only until the `AGENT_AUTHOR_SINCE` cutover |
| **Kill switch and daily caps** | Autonomy is bounded: one switch stops every agent, and caps keep usage inside the subscription and the $0 budget. | live |
| **Escalation protocol** (Needs Commander, every escalation ends with a `Suggested reason:` line) | I see why an agent stopped and what it recommends, and War Room never shows an unexplained escalation. | live (OPS-171) |
| **Audit trail** (dispatch run log mirrored to Linear, decision records, War Room) | Human-on-the-loop only works if every action and its reason is visible after the fact. | live; decision log issue configured (SLTY-255, merged) |
| **Fail closed everywhere** | Unknown or unreadable settings mean Guarded, any unreadable gate check holds the PR, and a red `main` after an auto-merge pauses Express. Missing facts make the Factory more careful, never less. | live |
| **Context engineering** (preloaded procedure, generated `AGENTS.md` code map, a compiled mission brief, one-call start) | Builders start at the test, not the search. Baseline from 30 runs: a median of 13 tool calls and 83 seconds before the first edit. | planned (SLTY-269, SLTY-200) |
| **Speed program** (parallel tests, resume after interruption, worktree cleanup, self-review, no overlapping builds, affected-tests-only CI, cycle-time metrics) | Removes rework and waiting, the two real sources of delay, and measures it. | planned (SLTY-270, 271, 272, 264, 266, 267, 268) |
| **"No bottlenecks, ever"** (standing build rule, theory of constraints) | The system moves at its slowest step, so each design names its slowest step, each phase retro measures it, and every bottleneck found gets a ticket before the next phase. Measured limits and fixes: [`playbook/patterns/speed-and-bottlenecks.md`](../patterns/speed-and-bottlenecks.md). | rule and evidence live; wired into `CLAUDE.md` and the system-design skill by SLTY-275 |

Patterns at work: orchestrator-worker, policy as code, maker-checker and separation of duties, least privilege, fail closed, bounded loops, human-on-the-loop, generated documentation with drift checks, risk-based change approval.

## Consequences
- **Easier:** adding a repo is a registry row plus a mode, not a new system. Every policy change is a reviewed PR with tests. Parallel builders scale until the Mac's limit.
- **Harder:** more shell scripts and tests to maintain. Claude Code features (subagent frontmatter, hooks) are a platform dependency: `tests/agent-tools.test.sh` pins the behavior we rely on, and the facts are re-checked against the docs on upgrades.
- **Watch:** the measured limits and their fixes in [`playbook/patterns/speed-and-bottlenecks.md`](../patterns/speed-and-bottlenecks.md) (plan usage, Actions minutes, one Mac's cores); builder count against the Mac's cores (cap 4–5); GitHub Free means detection (the attest job) rather than prevention for anything that holds a write token; cycle time per stage and first-pass approval rate (SLTY-268).
- **Revisit:** a free GitHub org with a fork-based flow (real prevention) if detection proves too weak; a hosted runner if one Mac becomes the bottleneck.

## Factory v1 ready
Not yet. Set by OPS-77 when the end-to-end drill passes, with links to its evidence.
