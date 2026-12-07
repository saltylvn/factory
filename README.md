# Factory

My agentic software building system: the playbook, tools, skills and templates that every project I build starts from, plus the agent runtime my products use.

Lives at `~/Builder` on my Mac; this repo (`saltylvn/factory`, private) is its history and backup.

**War Room:** https://war-room-salty17.vercel.app (live mission control; Vercel login required; repo `saltylvn/war-room`).

## The team: Special Ops

I am the **Commander**. Five named agents work for me; helpers spin up per task.

| Call sign | Role | What it does | Command | Never does | Status | Color |
|---|---|---|---|---|---|---|
| **Commander** (me) | Human in charge | Green-lights missions (moves them to Todo), merges PRs, owns anything outward-facing | — | — | — | green `#629c5b` |
| **Overwatch** | Chief of staff | Reads Linear + GitHub, sends the **sitrep**, flags what needs me | `/sitrep`, `/stand-down`, `/dispatch` | Code, merge, contact anyone | Live | black `#1d1d1d` |
| **Planner** | Architect | Turns an idea into an **OPORD** (design doc) and **missions** (Linear issues) | `/plan <project> <idea>` | Write code, move missions to Todo | Live | yellow `#ffac00` |
| **Breacher** | Builder | Takes one green-lit mission → branch → tests → PR with evidence | `/breach OPS-N` | Touch `main`, take `human` missions, merge | Live | blue `#78afd7` |
| **Sentinel** | Inspector | Independent review of every PR against the mission and my quality bar | `/sentinel OPS-N` | Edit the branch it reviews, merge | Live | red `#e94826` |
| **Recon** | Scout | Docs, tool audits, "does this already exist?" | `/recon OPS-N` (missions labelled `needs-intel`) | Install or adopt anything | Live | purple `#a98bd9` |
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
  LN[("Linear<br/>ops board")]
  GH[("GitHub<br/>PRs + CI")]
  subgraph APPS["My apps"]
    OP["Operators<br/>Strands agents"]
  end

  CMD -->|"idea: /plan"| PL
  PL -->|"OPORD + missions in Backlog"| LN
  CMD -->|"green light: Todo"| LN
  LN -->|"/breach OPS-N"| BR
  BR -->|sends| TM
  SE -->|sends| TM
  RC -.->|intel| PL
  RC -.->|intel| BR
  BR -->|"PR + evidence"| GH
  GH --> SE
  SE -->|verdict| GH
  OW -->|reads| LN
  OW -->|reads| GH
  OW -->|sitrep| CMD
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

**Vocabulary**, in software development lifecycle (SDLC) order. Each Factory term sits beside the industry term, so the work maps to how teams everywhere build software:

| SDLC phase | Factory term | Industry term | What it is here |
|---|---|---|---|
| Requirements | idea | problem statement | The goal I hand Planner (`/plan`) |
| Requirements | Recon intel | spike / technical research | Sourced findings and open-source audits before deciding |
| Design | OPORD | design doc (RFC) | Approach, decisions with alternatives, open questions |
| Design | registry audit | dependency review (supply-chain check) | `toolbox/registry.md`: pinned version, license, verdict |
| Planning | mission | ticket / user story with acceptance criteria | One Linear issue, sized for one PR |
| Planning | ops board | backlog / kanban board | Linear, also the agents' shared state (blackboard pattern) |
| Planning | green light | approval gate (change control) | I move a mission to Todo; no agent can |
| Build | dispatch | work scheduler (orchestrator) | `/dispatch` routes missions by rules in `route.sh` |
| Build | worktree | feature branch, isolated checkout | One per mission; never the default branch |
| Build | tests first | test-driven development (TDD) | Failing test, then code, then refactor |
| Test | check command | CI pipeline / quality gate | Lint, typecheck and tests; required to merge |
| Review | Sentinel verdict | code review | Criteria, quality and security, Round N/3 |
| Review | Needs Commander | escalation / blocked status | A decision parked for me (`playbook/patterns/agent-comms.md`) |
| Release | merge | integration to main (release) | Only I merge, only when CI is green |
| Operate | sitrep | status report (daily standup) | Overwatch's summary of what needs me |
| Operate | War Room | ops dashboard (observability) | Read-only view of agents, missions and PRs |
| Operate | stand down | kill switch (circuit breaker) | `/stand-down`; every agent checks it first |

Rules of engagement and phases: [`playbook/design/special-ops-team.md`](playbook/design/special-ops-team.md). Agent definitions: [`agents/`](agents/).

## How it works
1. **Backlog:** Linear (team OPS, one project per repo). I move an issue to Todo when it is ready.
2. **Build:** a Claude Code session takes the issue on its own branch: spec → code → tests → PR.
3. **Review:** CI and `/steward` handle checks and review comments; the agent comments evidence on the issue.
4. **Merge:** I approve and merge on GitHub. Nothing outward-facing happens without me.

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
git clone https://github.com/saltylvn/factory ~/Builder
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
