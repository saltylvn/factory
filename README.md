# Factory

My agentic software building system: the playbook, tools, skills and templates that every project I build starts from, plus the agent runtime my products use.

Lives at `~/Builder` on my Mac; this repo (`saltylvn/factory`, private) is its history and backup.

**War Room:** https://war-room-salty17.vercel.app (live ops dashboard; Vercel login required; repo `saltylvn/war-room`).

## The team: Special Ops

I am the **Commander**. Five named agents work for me; helpers spin up per task.

| Agent name | Role | What it does | Command | Never does | Status |
|---|---|---|---|---|---|
| **Commander** (me) | Human in charge | Approves tickets (moves them to Todo), merges PRs, owns anything outward-facing | — | — | — |
| **Overwatch** | Chief of staff | Reads Linear + GitHub, sends the **status report**, flags what needs me | `/sitrep`, `/stand-down`, `/dispatch` | Code, merge, contact anyone | Live |
| **Planner** | Architect | Turns an idea into a **design doc** and **tickets** (Linear issues) | `/plan <project> <idea>` | Write code, move tickets to Todo | Live |
| **Breacher** | Builder | Takes one approved ticket → branch → tests → PR with evidence | `/breach OPS-N` | Touch `main`, take `human` tickets, merge | Live |
| **Sentinel** | Inspector | Independent review of every PR against the ticket and my quality bar | `/sentinel OPS-N` | Edit the branch it reviews, merge | Live |
| **Recon** | Scout | Research (spikes), docs, tool audits, "does this already exist?" | `/recon OPS-N` (tickets labelled `needs-intel`) | Install or adopt anything | Live |
| **Teams** (Alpha, Bravo…) | Subagents | Short-lived helpers Breacher and Sentinel send out for independent tasks | — | Outlive their task | Live |
| **Operators** | Product agents | Strands agents inside my apps (`createAgent()`, Gemini → Groq) | — | Act outside their app's tools | Pilot |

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
  LN[("Linear<br/>backlog")]
  GH[("GitHub<br/>PRs + CI")]
  subgraph APPS["My apps"]
    OP["Operators<br/>Strands agents"]
  end

  CMD -->|"idea: /plan"| PL
  PL -->|"design doc + tickets in Backlog"| LN
  CMD -->|"approval: Todo"| LN
  LN -->|"/breach OPS-N"| BR
  BR -->|sends| TM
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
```

**Vocabulary**, in software development lifecycle (SDLC) order. The Factory uses standard SDLC terms; agent and role names (Commander, Overwatch, Planner, Breacher, Sentinel, Recon, Teams, Operators) stay. Commands, scripts, labels and the Needs Commander status keep their old names until their rename tickets land ([decision](playbook/decisions/2026-12-07-sdlc-wording.md)).

| SDLC phase | term | formerly |
|---|---|---|
| Requirements | research (spike) | intel |
| Design | design doc | OPORD |
| Planning | ticket | mission |
| Planning | backlog | ops board |
| Planning | approval | green light |
| Operate | status report | sitrep |
| Operate | ops dashboard | mission control |
| Operate | kill switch | stand down |
| All phases | agent name | call sign |
| All phases | operating rules | rules of engagement |

Operating rules and phases: [`playbook/design/special-ops-team.md`](playbook/design/special-ops-team.md). Agent definitions: [`agents/`](agents/).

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
