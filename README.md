# The Factory

**An agentic software delivery system: AI agents plan, build, test and review code; tested scripts gate every approval and merge; a human keeps the decisions.**

The Factory is the playbook, tools, skills, templates and agent runtime that every project I build starts from. It lives at `~/Builder` on my Mac; this repo is its history and backup.

![Status](https://img.shields.io/badge/status-v1.0%20built%20%26%20locally%20verified-629c5b) ![Budget](https://img.shields.io/badge/budget-%240%20(free%20tiers)-1d1d1d) ![License](https://img.shields.io/badge/license-MIT-78afd7)

## At a glance

### For leaders: the problem and the value
| | |
|---|---|
| **The problem** | AI coding agents are fast but hard to trust: they can skip tests, review their own work, act under a person's account and merge anything. Most teams either keep a human on every step (slow) or trust the agent (risky). |
| **What The Factory does** | It runs AI agents inside the same controls a strong engineering team uses: a written plan and acceptance criteria, tests first, an independent reviewer, least privilege, an audit trail and a human sign-off. The controls are code with tests, not instructions in a prompt. |
| **What it changes** | My hands-on work per ticket drops to two decisions: approve it, then merge it. Planning, building, testing and review run between them, with up to 4 to 5 tickets built in parallel. Express mode (built, switched on at v2.0) takes low-risk tickets to zero touches while risky ones still wait for me. |
| **Proof so far** | 150 merged pull requests, most built by the agents themselves; 74 test files guarding the scripts, gates and guard; 12 decision records; a threat model and runbooks; no paid services (GitHub Actions runs on a $10 spending limit since 16 Dec). |
| **Honest gaps** | Minutes saved per change versus doing it by hand are not measured yet: the first product tickets in 2027 will measure it. The final strict-mode proofs are planned for the v2.0 cutover in January. |

### For engineers: what to look at
| Area | What is here | Start with |
|---|---|---|
| **Orchestration** | Orchestrator-worker agents; routing is tested shell code (`route.sh`), not model judgment | [Architecture decision](playbook/decisions/2026-12-09-factory-v1-architecture.md) |
| **Guardrails** | A PreToolUse guard on every agent tool call, fail-closed gates, a kill switch and daily caps | [`scripts/agent-guard.sh`](scripts/agent-guard.sh), [threat model](playbook/threat-model.md) |
| **Identity and separation of duties** | One GitHub App per role, so the builder and the reviewer post under their own ids; an attest job re-reads GitHub's own record | [`scripts/app-token.sh`](scripts/app-token.sh), [`scripts/attest.sh`](scripts/attest.sh) |
| **Policy as code** | Approval and merge decisions are scripts with tests; risky paths never auto-merge | [`skills/dispatch/scripts/merge-gate.sh`](skills/dispatch/scripts/merge-gate.sh), [`ops/risky-paths.txt`](ops/risky-paths.txt) |
| **Testing and evals** | 74 shell test suites with negative controls; golden eval cases for the builder and the reviewer; CI runs only the affected tests on low-risk PRs | [`tests/`](tests/), [`evals/`](evals/), [`.github/workflows/ci.yml`](.github/workflows/ci.yml) |
| **Context engineering** | A generated code map every agent loads, a preloaded role procedure, a brief compiled per ticket, a one-call start, a definition of ready for tickets, cold-start metrics | [`AGENTS.md`](AGENTS.md), [`brief.sh`](skills/breach/scripts/brief.sh), [shared context design](playbook/design/shared-context.md) |
| **Product agents** | `createAgent()` on Strands Agents (Gemini with Groq fallback), with limits, audit hooks and evals | [`projects/_sandbox/strands-pilot`](projects/_sandbox/strands-pilot) |
| **Evals** | A golden set for the reviewer (16 fixture PRs: planted defects in six categories, plus clean controls for false alarms, three drawn from real Frisco reviews) and one for the builder (hidden acceptance tests, proven to fail before and pass after); a versioned run record | [`evals/README.md`](evals/README.md) |
| **Decisions** | Every major choice with the options turned down | [DECISIONS.md](DECISIONS.md), [build plan](playbook/build-plan.md) |

**Building agent systems yourself?** [The Factory for AI engineers](AI-ENGINEERING.md) is the technical tour: AI design (which model does what, and what no model may decide), system design, context design, evals and architecture, with what is proven and what is not.

**Stack:** Claude Code (Opus, Sonnet, Haiku per stage), GitHub Issues, Apps and Actions, Bash with `jq`, TypeScript and Node 24 for the agent kit, Strands Agents, Gemini and Groq free tiers.

## Status: v1.0, built and locally verified (2026-12-11)
[Release notes](https://github.com/saltylvn/factory/releases/tag/v1.0) · [build plan](playbook/build-plan.md) · next: milestone `v2.0`

| | What | Evidence |
|---|---|---|
| **Works today** | A ticket goes from plan to a reviewed, tested pull request; I merge. The work queue, the agents' actions and the reviews sit on one GitHub timeline, each under its role's own identity | 150 merged PRs; builder and Sentinel post as their own GitHub Apps |
| **Built and tested, switched off** | Strict identity checks, the enforcing attest job, the merge gate | 74 test files with negative controls; `bash scripts/check.sh` |
| **Not proven yet (v2.0)** | The end-to-end drill's last items, the cutover, one pull request merged in strict mode | Planned for January; GitHub Actions runs again since 16 Dec ([reset-day runbook](playbook/runbooks.md)) |

**New to this?** Start with [How The Factory works](HOW-IT-WORKS.md), a plain-language guide with diagrams: the pipeline, the safety layers, when I am in the loop and when agents work alone, what runs on my computer and what runs in the cloud, how to set it up on another machine, how time is saved, and what was left out on purpose.

**Build agents for a living?** [The Factory for AI engineers](AI-ENGINEERING.md) goes through the AI design, system design, context design, evals and architecture, each claim linked to its file.

**Want the reasons?** [Decisions](DECISIONS.md) lists every important choice, why it was made, and the options that were turned down.

**Reading this repo in 10 minutes:** this page (architecture and team), then the [build plan](playbook/build-plan.md) (decisions D1 to D14 with alternatives and trade-offs), the [threat model](playbook/threat-model.md), the [runbooks](playbook/runbooks.md), and [lessons](playbook/lessons.md).

**War Room:** the read-only ops dashboard for this pipeline, in its own repo (`saltylvn/the-war-room`). The live deployment is private (Vercel login required): https://war-room-salty17.vercel.app

## Daily use: the short loop
| I want to | I run | I get |
|---|---|---|
| Turn an idea into work | `/plan <project> <idea>` | A design doc and tickets in the backlog |
| Start work | `/approve GH-N` | The ticket moves to Todo |
| Build it | `/breach GH-N` | A branch, tests first, a pull request with evidence |
| Check it | `/sentinel GH-N` | A signed verdict against the acceptance criteria (at most 3 rounds) |
| Ship it | I merge the pull request | Done; the ticket closes |
| See where things stand | `/status-report` | What moved, what is held, what needs me |
| Stop everything | `/kill-switch` | Every agent run stops before any change |

My two decisions per ticket are the approval and the merge. Everything between them is the agents' work.

## Architecture (one page)
Agents do the work; tested scripts make every approval and merge decision; every agent action passes a guard; every role has its own identity. Full reasoning: [decision record](playbook/decisions/2026-12-09-factory-v1-architecture.md). A private Notion page mirrors this plan; the repo is the source of truth.

```mermaid
flowchart TB
  CMD1(("Commander<br/>idea · approval"))

  subgraph PLAN["1 · Plan"]
    direction LR
    RC["Recon · Haiku<br/>research"] -.-> PL["Planner · Opus<br/>design doc + tickets"]
  end

  Q[("Work queue<br/>GitHub issues · state labels")]

  subgraph RUN["2 · Dispatch: tested scripts decide"]
    direction LR
    KS{{"Kill switch<br/>+ daily caps"}} -.->|stops all| RT{{"route.sh"}}
  end

  subgraph WORK["3 · Build and review"]
    direction LR
    BR["Breacher · Sonnet<br/>own worktree · tests first"] -->|PR + evidence| SE["Sentinel · Opus<br/>max 3 rounds"]
    SE -.->|changes| BR
  end

  GH[("GitHub<br/>pull request + CI")]
  CMD2(("Commander<br/>merges today"))
  MG{{"Merge gate<br/>off until v2.0"}}
  MAIN[("main")]

  subgraph TRUST["Trust layer"]
    direction LR
    GD["Guard hook<br/>every tool call · on"]
    ID["App identity per role<br/>builder + Sentinel on"]
    AT["Attest on GitHub<br/>report-only until v2.0"]
  end

  subgraph CTX["Shared context: every agent starts informed"]
    direction LR
    L0["Code map + shared facts<br/>AGENTS.md · every agent"]
    L1["Role procedure<br/>preloaded skill"]
    L2["Brief per run<br/>brief.sh · ticket, files, tests"]
    HO["Handoffs<br/>on the ticket trail"]
    L0 ~~~ L1 ~~~ L2 ~~~ HO
  end

  CMD1 --> PLAN --> Q --> RUN --> WORK --> GH
  GH --> CMD2 --> MAIN
  GH -.-> MG -.->|"low risk, after v2.0"| MAIN
  TRUST -.->|guards| WORK
  CTX -.->|loaded at start| PLAN
  CTX -.->|loaded at start| WORK

  classDef cmd fill:#629c5b,color:#0b0b0b,stroke:#629c5b
  classDef pl fill:#ffac00,color:#0b0b0b,stroke:#ffac00
  classDef rc fill:#a98bd9,color:#0b0b0b,stroke:#a98bd9
  classDef br fill:#78afd7,color:#0b0b0b,stroke:#78afd7
  classDef se fill:#e94826,color:#0b0b0b,stroke:#e94826
  classDef ops fill:#1d1d1d,color:#ededed,stroke:#1d1d1d
  classDef off fill:#eeeeee,color:#555555,stroke:#999999,stroke-dasharray:4 3
  class CMD1,CMD2 cmd
  class PL pl
  class RC rc
  class BR br
  class SE se
  class RT,KS ops
  class MG,AT off
  classDef ctx fill:#f5f5f5,color:#0b0b0b,stroke:#1d1d1d
  class L0,L1,L2,HO ctx
```

Solid lines run today. Shared context is what every agent loads before it acts, so it never has to search for it: one map of the repo for everyone, its own procedure, a brief compiled for this ticket, and the last agent's handoff ([design](playbook/design/shared-context.md)). Dashed grey boxes are built and tested but switched off until the v2.0 cutover.

| Component | Why it is there | Status |
|---|---|---|
| GitHub issues as the work queue | One board for people and agents; the state is a label (`state:todo`), so the ticket, PR, CI and review sit on one timeline. The queue is an interface ([`queue-interface.md`](playbook/patterns/queue-interface.md)): Linear ran it until 2026-12-10 and can come back as one adapter plus its contract test | live (phase 6) |
| Orchestrator (`/dispatch` + `route.sh`) | Routing is tested code, not model judgment: same snapshot, same actions | live |
| Hooked worker subagents | Parallel work, a fresh focused context per ticket, the guard on every call | live |
| Model per stage | Opus for judgment (plan, review), Sonnet for builds, Haiku for reports; up one model only after two failures | live |
| Worktree per ticket | Parallel builds never collide; `main` is never touched | live |
| Agent guard (PreToolUse hook) | Enforcement at the tool boundary, not in prompts; least privilege per role; fails closed | live; a deny-list, so the scoped App tokens are the real boundary (hardening sweep: GH-186) |
| Maker-checker review (≤ 3 rounds) | An independent check of every PR against its acceptance criteria; the loop is bounded | live |
| Gates as policy as code | Approve and merge are decided by scripts with tests; risky paths never auto-merge | live; merge gate off until the cutover (v2.0), then on for low-risk paths only |
| One identity per role | Every claim is checkable by an issued actor id; no role can pose as another | builder and Sentinel Apps live (their PRs and reviews post under their own ids); the merger App is first used at the cutover; strict checking is off until then (v2.0) |
| Verification by a different party | The party that benefits never checks itself; attest runs on GitHub's servers | built, report-only; enforcing after the cutover (v2.0) |
| Kill switch and daily caps | Bounded autonomy and a $0 budget | live |
| Audit trail | Human-on-the-loop needs every action and its reason visible | live |
| Shared context (context engineering) | Every agent starts knowing what it needs: a shared code map, a preloaded role procedure, a compiled brief, handoffs between agents ([design](playbook/design/shared-context.md); baseline: 13 tool calls, 83 s before a builder's first edit) | built for every agent (parts a to e merged: code map, briefs, one-call starts, handoffs, definition of ready). Measured 2026-12-21: calls per run fell for Breacher (23 to 11) and Sentinel (13 to 8), and first-request tokens fell for Breacher, Sentinel and Recon; Breacher is slower to its first edit and Sentinel Teams start heavier, fixed next (GH-297) |
| **No bottlenecks, ever** (build rule) | The system moves at its slowest step: every design names it, every phase retro measures it, every one found gets a ticket. Limits and fixes: [speed and bottlenecks](playbook/patterns/speed-and-bottlenecks.md) | rule and evidence live; wired into `CLAUDE.md` by GH-184 |

## The team: Special Ops

I am the **Commander**. Five named agents work for me; helpers spin up per task.

```mermaid
flowchart TB
  C["<b>Commander</b><br/>me, the human<br/>―――<br/>Approves tickets<br/>Merges changes"]
  P["<b>Planner</b><br/>the architect<br/>―――<br/>Turns an idea into<br/>a design and tickets<br/><i>model: Opus</i>"]
  R["<b>Recon</b><br/>the scout<br/>―――<br/>Researches tools<br/>and docs first<br/><i>model: Haiku</i>"]
  B["<b>Breacher</b><br/>the builder<br/>―――<br/>Writes tests and code<br/>for one ticket<br/><i>model: Sonnet</i>"]
  S["<b>Sentinel</b><br/>the inspector<br/>―――<br/>Reviews every change<br/>max 3 rounds<br/><i>model: Opus</i>"]
  O["<b>Overwatch</b><br/>the chief of staff<br/>―――<br/>Reports what moved<br/>and what needs me<br/><i>model: Haiku</i>"]
  BT["<b>Build Teams</b><br/>optional helpers for<br/>independent tasks"]
  ST["<b>Review Teams</b><br/>Alpha: security<br/>Bravo: tests"]
  B -.->|"sends out"| BT
  S -.->|"sends out"| ST
  classDef commander fill:#629c5b,color:#0b0b0b,stroke:#629c5b
  classDef planner fill:#ffac00,color:#0b0b0b,stroke:#ffac00
  classDef recon fill:#a98bd9,color:#0b0b0b,stroke:#a98bd9
  classDef breacher fill:#78afd7,color:#0b0b0b,stroke:#78afd7
  classDef sentinel fill:#e94826,color:#0b0b0b,stroke:#e94826
  classDef overwatch fill:#1d1d1d,color:#f5f5f5,stroke:#1d1d1d
  classDef bteam fill:#cfe3f2,color:#0b0b0b,stroke:#78afd7
  classDef steam fill:#f8c8bc,color:#0b0b0b,stroke:#e94826
  class C commander
  class P planner
  class R recon
  class B breacher
  class S sentinel
  class O overwatch
  class BT bteam
  class ST steam
```

Each colour belongs to one agent everywhere it is drawn. The light boxes are short-lived helpers that the agent above them sends out and that stop when their task is done.

| Agent name | Role | What it does | Command | Never does | Status | Color |
|---|---|---|---|---|---|---|
| **Commander** (me) | Human in charge | Approves tickets (moves them to Todo), merges PRs (in Express, only the risky ones), owns anything outward-facing | `/approve GH-N` or `/approve all` | — | — | green `#629c5b` |
| **Overwatch** | Chief of staff | Reads the GitHub queue and PRs, sends the **status report**, flags what needs me | `/status-report`, `/kill-switch`, `/dispatch` | Code, merge, contact anyone | Live | black `#1d1d1d` |
| **Planner** | Architect | Turns an idea into a **design doc** and **tickets** (GitHub issues) | `/plan <project> <idea>` | Write code, move tickets to Todo | Live | yellow `#ffac00` |
| **Breacher** | Builder | Takes one approved ticket → branch → tests → PR with evidence | `/breach GH-N` | Touch `main`, take `human` tickets, merge | Live | blue `#78afd7` |
| **Sentinel** | Inspector | Independent review of every PR against the ticket and my quality bar | `/sentinel GH-N` | Edit the branch it reviews, merge | Live | red `#e94826` |
| **Recon** | Scout | Research (spikes), docs, tool audits, "does this already exist?" | `/recon GH-N` (tickets labelled `needs-research`; `needs-intel` until the rename) | Install or adopt anything | Live | purple `#a98bd9` |
| **Teams** (Alpha, Bravo…) | Subagents | Short-lived helpers Breacher and Sentinel send out for independent tasks | — | Outlive their task | Live | tint of lead: light blue `#cfe3f2` (Breacher), light red `#f8c8bc` (Sentinel) |
| **Operators** | Product agents | Strands agents inside my apps (`createAgent()`, Gemini → Groq) | — | Act outside their app's tools | Pilot | pink `#e58fb5` |

**How each agent starts and hands off** (shared context, details in [AI-ENGINEERING.md](AI-ENGINEERING.md#3-context-design)):

| Agent | Model | First call (gates run in code) | Reads from the last agent | Leaves for the next |
|---|---|---|---|---|
| Planner | Opus | [`plan-start.sh`](skills/plan/scripts/plan-start.sh) | Recon's `Findings:` | Tickets with `Area:` and `Context:`, linted by [`ticket-ready.sh`](scripts/ticket-ready.sh) |
| Recon | Haiku | [`recon-start.sh`](skills/recon/scripts/recon-start.sh) | The ticket's question | A `Findings:` block: answer, sources, verdict |
| Breacher | Sonnet | [`breach-start.sh`](skills/breach/scripts/breach-start.sh) | Planner's `Context:`; Sentinel's findings on a fix round | A `Handoff:` block: files, the test for each criterion, commands |
| Sentinel and Teams | Opus, Sonnet | [`sentinel-start.sh`](skills/sentinel/scripts/sentinel-start.sh) | Breacher's facts, never its reasoning | Findings with category slugs, all in round 1 |
| Overwatch | Haiku | [`status-start.sh`](skills/status-report/scripts/status-start.sh) | Every agent's last signed comment | The status report |

Team chart, operating rules, phases and the vocabulary (SDLC terms and what each replaced): [`playbook/design/special-ops-team.md`](playbook/design/special-ops-team.md). Agent definitions: [`agents/`](agents/).

## How it works: the SDLC is the core method
Every piece of work runs the **software development life cycle (SDLC)**, one ticket at a time. The build loop is the SDLC with agents doing the work and me holding the gates (approve, merge). War Room shows the same loop at the top of the page, with each stage's SDLC phase and live counts.

| # | Stage | SDLC phase | Who | Gate / output |
|---|---|---|---|---|
| 1 | **Plan** | Planning · Requirements · Design | Commander (me), Planner, Recon | Design doc + tickets with acceptance criteria |
| 2 | **Approve** | Approval (sign-off) | Commander (me); in Express, `auto-approve.sh` for low-risk tickets | Human approval: ticket moves Backlog → Todo |
| 3 | **Build** | Implementation | Breacher (+ Team Alpha, Team Bravo) | Branch, tests first, PR with evidence |
| 4 | **Review** | Testing · Code review | Sentinel (+ Team Alpha, Team Bravo); Breacher fixes | CI green + signed verdict, at most 3 rounds |
| 5 | **Merge** | Release (deploy) | Commander (me); in Express, the merge gate script | I merge, or the gate merges a low-risk PR (every gate check passes); Vercel deploys from `main` |
| 6 | **Done** | Maintenance · Monitoring | Overwatch | Ticket closed, status report, next ticket dispatched |

Overwatch dispatches on a schedule (every 20 minutes configured, not yet measured) and watches all stages. No stage is skipped: no build without an approved ticket, no merge without green CI and a Sentinel approval. Lessons from each loop go to `playbook/lessons.md` ([decision](playbook/decisions/2026-12-07-sdlc-core-method.md)).

## Modes: Guarded and Express
Each repo runs in a mode set in `ops/factory-settings.md` (changed only by a pull request I merge).
- **Guarded** (human-in-the-loop, the default): I approve every ticket and merge every PR.
- **Express** (human-on-the-loop): low-risk tickets are auto-approved and low-risk PRs are merged by `merge-gate.sh` when CI, Sentinel, labels, settings and the risky-change list all pass. Risky changes still wait for me. Agents never decide a merge.
- **Fail closed:** anything unreadable means Guarded; any gate check that can't be read holds the PR. Kill switch and caps hold in both modes.
- **Status:** Express ships disabled (`MERGE_GATE_ENABLED` unset) until its preconditions land.

Operating rules: [`playbook/patterns/modes.md`](playbook/patterns/modes.md). Why: [decision](playbook/decisions/2026-12-09-guarded-express-modes.md).

Products get agents through `createAgent()` (Strands Agents, Gemini with Groq fallback, limits, audit hooks, kill switch, evals). Full design: [`playbook/system-design.md`](playbook/system-design.md).

## Layout
| Path | What |
|---|---|
| `playbook/` | How I build: system design, stack, patterns, decisions, lessons |
| `toolbox/` | Audited open-source tools: `registry.md` (pinned versions, verdicts), audits |
| `skills/` | Claude skills, symlinked into `~/.claude/skills`: the pipeline (`plan`, `approve`, `breach`, `sentinel`, `recon`, `dispatch`, `status-report`, `kill-switch`) and the workspace (`new-project`, `update-index`, `audit-oss`, `system-design`) |
| `agents/` | The hooked subagents (Planner, Breacher, Sentinel and its Teams, Recon, Overwatch) |
| `ops/` | Settings, the identity registry, the project registry, the risky-paths list |
| `tests/` | 74 test files for the scripts, gates and guard |
| `evals/` | Golden eval sets for Sentinel and Breacher, their validators and the run record |
| `projects/_templates/starter` | Starter for every new project, including the agent kit |
| `projects/_sandbox/strands-pilot` | Reference agent: DuckDB analyst with evals |
| `projects/INDEX.md` | Catalog of my projects (each is its own repo, gitignored here) |
| `scripts/` | `bootstrap.sh` (set up a machine), `check.sh` (what CI runs), the guard and the token scripts |

## Set up on a new machine
```bash
git clone https://github.com/saltylvn/factory ~/Builder
bash ~/Builder/scripts/bootstrap.sh
```
Then clone the project repos listed in `projects/INDEX.md` into `~/Builder/projects/`.

## Working on the Factory itself
- Branch + PR for every change; `main` only moves through merged PRs.
- `bash scripts/check.sh` before pushing (same as CI): scripts parse, agent kit copies match, no secrets, the script tests pass, pilot typechecks.
- Decisions go in `playbook/decisions/`; tools need an audit and a registry row before use.

## Adding to it
| To add | Do |
|---|---|
| A new project | `/new-project` (design approval first, then scaffolds from the starter) |
| A tool or library | `/audit-oss`, then a row in `toolbox/registry.md` |
| A repeatable workflow | A skill in `skills/<name>/SKILL.md`, then `bash scripts/bootstrap.sh` to link it |
| A cross-project decision | `playbook/decisions/YYYY-MM-DD-<slug>.md` |
| A change to the agent kit | Edit the starter copy, mirror it to the pilot (CI fails on drift) |

Budget: $0. Claude Code subscription plus free tiers only.

## License and security
[MIT](LICENSE). To report a security problem, see [SECURITY.md](SECURITY.md).
