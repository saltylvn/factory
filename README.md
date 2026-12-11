# Factory

My agentic software building system: the playbook, tools, skills and templates that every project I build starts from, plus the agent runtime my products use.

Lives at `~/Builder` on my Mac; this repo (`saltylvn/the-factory`, private) is its history and backup.

**War Room:** https://war-room-salty17.vercel.app (live ops dashboard; Vercel login required; repo `saltylvn/the-war-room`).

## Architecture (one page)
Agents do the work; tested scripts make every approval and merge decision; every agent action passes a guard; every role has its own identity. Full reasoning: [decision record](playbook/decisions/2026-12-09-factory-v1-architecture.md). Notion mirror (read-only copy; the repo is the source of truth): [FACTORY Master Page](https://app.notion.com/p/431a12ce44918111bc40f8654cc75664).

```mermaid
flowchart LR
  CMD(("Commander"))
  LN[("GitHub Issues<br/>tickets = work queue")]
  GH[("GitHub<br/>PRs + CI")]

  subgraph PLAN["Plan and approve"]
    PL["Planner · Opus<br/>design doc + tickets"]
    RC["Recon · Haiku<br/>research"]
    AA{{"auto-approve.sh<br/>Express, low risk only"}}
  end

  subgraph ORCH["Orchestrator: /dispatch (every 20 min configured, not yet measured)"]
    RT{{"route.sh · caps.sh · budget.sh<br/>decides every action"}}
    KS{{"kill switch"}}
  end

  subgraph WORK["Workers: hooked subagents, in parallel"]
    BR["Breacher × 4–5 · Sonnet<br/>one worktree per ticket"]
    SE["Sentinel · Opus<br/>+ Teams Alpha/Bravo · Sonnet"]
  end

  GD["agent-guard.sh<br/>hook on every tool call"]

  subgraph GATES["Gates: policy as code"]
    MG{{"merge-gate.sh<br/>CI · review · labels · settings · risk · attest"}}
    VA{{"verify-actors.sh · factory-attest<br/>(built, report-only until cutover)"}}
  end

  subgraph IDS["Identities"]
    GA["GitHub Apps<br/>builder live · sentinel, merger wired, off until cutover"]
  end

  OBS["Audit trail<br/>run log · decision records · War Room"]

  CMD -->|idea| PL
  RC -.->|research| PL
  PL -->|tickets| LN
  CMD -->|approve| LN
  AA -->|approve low risk| LN
  LN --> RT
  KS -.->|stops everything| RT
  RT -->|build, fix| BR
  RT -->|review| SE
  GD -.->|guards| BR
  GD -.->|guards| SE
  GA -.->|"builder token (live)"| BR
  GA -.->|"sentinel token (planned)"| SE
  BR -->|PR + test evidence| GH
  SE -->|signed verdict| GH
  GH --> MG
  VA --> MG
  MG -->|"merge low risk (gate off until identities land)"| GH
  CMD -->|merge risky| GH
  RT --> OBS
  MG --> OBS
  OBS -->|status report| CMD

  classDef cmd fill:#629c5b,color:#0b0b0b,stroke:#629c5b
  classDef pl fill:#ffac00,color:#0b0b0b,stroke:#ffac00
  classDef rc fill:#a98bd9,color:#0b0b0b,stroke:#a98bd9
  classDef br fill:#78afd7,color:#0b0b0b,stroke:#78afd7
  classDef se fill:#e94826,color:#0b0b0b,stroke:#e94826
  classDef ow fill:#1d1d1d,color:#ededed,stroke:#1d1d1d
  class CMD cmd
  class PL pl
  class RC rc
  class BR br
  class SE se
  class RT ow
```

| Component | Why it is there | Status |
|---|---|---|
| GitHub issues as the work queue | One board for people and agents; the state is a label (`state:todo`), so the ticket, PR, CI and review sit on one timeline. The queue is an interface ([`queue-interface.md`](playbook/patterns/queue-interface.md)): Linear ran it until 2026-12-10 and can come back as one adapter plus its contract test | live (phase 6) |
| Orchestrator (`/dispatch` + `route.sh`) | Routing is tested code, not model judgment: same snapshot, same actions | live; parallel actions (OPS-61) |
| Hooked worker subagents | Parallel work, a fresh focused context per ticket, the guard on every call | live |
| Model per stage | Opus for judgment (plan, review), Sonnet for builds, Haiku for reports; up one model only after two failures | live |
| Worktree per ticket | Parallel builds never collide; `main` is never touched | live |
| Agent guard (PreToolUse hook) | Enforcement at the tool boundary, not in prompts; least privilege per role; fails closed | live; env-tampering rules in progress (OPS-254) |
| Maker-checker review (≤ 3 rounds) | An independent check of every PR against its acceptance criteria; the loop is bounded | live |
| Gates as policy as code | Approve and merge are decided by scripts with tests; risky paths never auto-merge | live; merge gate off until OPS-165, then on at the cutover for low-risk paths |
| One identity per role | Every claim is checkable by an issued actor id; no role can pose as another | builder App live; Sentinel and Merger ids wired into the gate, off until the cutover (OPS-179); one tracker, so one identity model (GitHub Apps), since the queue moved to GitHub |
| Verification by a different party | The party that benefits never checks itself; attest runs on GitHub's servers | built (OPS-182, OPS-183); enforcing only after the cutover |
| Kill switch and daily caps | Bounded autonomy and a $0 budget | live |
| Audit trail | Human-on-the-loop needs every action and its reason visible | live |
| Context engineering | Builders start at the test, not the search (baseline: 13 tool calls, 83 s before the first edit) | planned (SLTY-269) |
| **No bottlenecks, ever** (build rule) | The system moves at its slowest step: every design names it, every phase retro measures it, every one found gets a ticket. Limits and fixes: [speed and bottlenecks](playbook/patterns/speed-and-bottlenecks.md) | rule and evidence live; wired into `CLAUDE.md` by SLTY-275 |

## The team: Special Ops

I am the **Commander**. Five named agents work for me; helpers spin up per task.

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

```mermaid
flowchart TB
  CMD(("Commander<br/>(me)"))
  subgraph HQ["Factory HQ"]
    OW["Overwatch<br/>chief of staff"]
    PL["Planner<br/>architect"]
    BR["Breacher<br/>builder"]
    SE["Sentinel<br/>inspector"]
    RC["Recon<br/>scout"]
    TM["Teams<br/>subagents"]
  end
  LN[("GitHub issues<br/>backlog")]
  GH[("GitHub<br/>PRs + CI")]
  subgraph APPS["My apps"]
    OP["Operators<br/>Strands agents"]
  end

  CMD -->|"idea: /plan"| PL
  PL -->|"design doc + tickets in Backlog"| LN
  CMD -->|"approval: Todo"| LN
  LN -->|"/breach GH-N"| BR
  BR -->|sends| TM
  SE -->|sends| TM
  RC -.->|research| PL
  RC -.->|research| BR
  BR -->|"PR + evidence"| GH
  GH --> SE
  SE -->|verdict| GH
  OW -->|reads| LN
  OW -->|reads| GH
  OW -->|"status report"| CMD
  CMD -->|merge| GH
  GH -. ships .-> APPS

  %% Agent colors: playbook/decisions/2026-12-07-agent-colors.md
  classDef cmd fill:#629c5b,color:#0b0b0b,stroke:#629c5b
  classDef ow fill:#1d1d1d,color:#ededed,stroke:#1d1d1d
  classDef pl fill:#ffac00,color:#0b0b0b,stroke:#ffac00
  classDef rc fill:#a98bd9,color:#0b0b0b,stroke:#a98bd9
  classDef br fill:#78afd7,color:#0b0b0b,stroke:#78afd7
  classDef tm fill:#cfe3f2,color:#0b0b0b,stroke:#f8c8bc,stroke-width:3px
  classDef se fill:#e94826,color:#0b0b0b,stroke:#e94826
  classDef op fill:#e58fb5,color:#0b0b0b,stroke:#e58fb5
  class CMD cmd
  class OW ow
  class PL pl
  class RC rc
  class BR br
  class TM tm
  class SE se
  class OP op
```

**Vocabulary**, in software development lifecycle (SDLC) order. The Factory uses standard SDLC terms; agent and role names (Commander, Overwatch, Planner, Breacher, Sentinel, Recon, Teams, Operators) stay. Commands, scripts, labels and the Needs Commander status keep their old names until their rename tickets land ([decision](playbook/decisions/2026-12-07-sdlc-wording.md)).

| SDLC phase | term | formerly |
|---|---|---|
| Requirements | research (spike) | intel |
| Design | design doc | OPORD |
| Planning | ticket | mission |
| Planning | backlog | ops board |
| Planning | human approval | green light |
| Operate | status report | sitrep |
| Operate | ops dashboard | mission control |
| Operate | kill switch | stand down |
| All phases | agent name | call sign |
| All phases | operating rules | rules of engagement |

Operating rules and phases: [`playbook/design/special-ops-team.md`](playbook/design/special-ops-team.md). Agent definitions: [`agents/`](agents/).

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
| `skills/` | Claude skills (`new-project`, `update-index`, `audit-oss`), symlinked into `~/.claude/skills` |
| `projects/_templates/starter` | Starter for every new project, including the agent kit |
| `projects/_sandbox/strands-pilot` | Reference agent: DuckDB analyst with evals |
| `projects/INDEX.md` | Catalog of my projects (each is its own repo, gitignored here) |
| `scripts/` | `bootstrap.sh` (set up a machine), `check.sh` (what CI runs) |

## Set up on a new machine
```bash
git clone https://github.com/saltylvn/the-factory ~/Builder
bash ~/Builder/scripts/bootstrap.sh
```
Then clone the project repos listed in `projects/INDEX.md` into `~/Builder/projects/`.

## Working on the Factory itself
- Branch + PR for every change; `main` only moves through merged PRs.
- `bash scripts/check.sh` before pushing (same as CI): scripts parse, agent kit copies match, no secrets, pilot typechecks.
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
