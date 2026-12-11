# Design: the Special Ops team (The Factory's build agents)

Status: **approved** by the Commander 2026-12-04 (naming and structure as-is) · Extends `../system-design.md` (Factory, roadmap 4 and 6)

## Goal
A small team of AI agents that plans, builds, reviews and reports on my projects, while I keep every decision that matters. I am the **Commander**.

## Roster
| Agent name | Role | Does | Never does | Tools (least privilege) | Color |
|---|---|---|---|---|---|
| **Overwatch** | Chief of staff | Triages the backlog (GitHub issues), routes work to the team, writes the **status report**, asks me for decisions | Code, merge, contact anyone | Read: the GitHub queue and PRs. Write: nothing itself; queue changes go through the Dispatcher App (`queue-interface.md`) | black `#1d1d1d` |
| **Planner** | Architect | Turns an idea into a **design doc** and **tickets** (GitHub issues: goal, acceptance criteria, files/area) in Backlog | Write code; move issues to Todo | Read: repo, docs. Write: design docs (files), Backlog tickets through the queue writer | yellow `#ffac00` |
| **Breacher** | Builder | Takes one ticket (`agent-ok` + Todo), works in its own worktree and branch, test-first, opens a PR, comments evidence | Touch `main`, take `human` tickets, merge | Repo edit, git on its branch, push and PR as the agent GitHub App (`breach-push.sh`, `breach-pr.sh`); its ticket comment is a `QUEUE` line the caller applies | blue `#78afd7` |
| **Sentinel** | Inspector | Reviews each PR against the ticket's acceptance criteria, my quality bar and security; posts a verdict | Edit the branch it reviews | Read-only repo, `skills/sentinel/scripts/review.sh` (posts as the Sentinel App) | red `#e94826` |
| **Recon** | Scout | Research (spikes): docs lookups (Context7), tool audits (`/audit-oss`), "does this already exist?" | Install or adopt anything | Read-only web/docs, write audit notes | purple `#a98bd9` |
| **Teams** | Subagents | Short-lived helpers Breacher and Sentinel send out per task (implement, write tests, security pass) | Outlive their task | Inherit their parent's limits | tint of lead: light blue `#cfe3f2` (Breacher), light red `#f8c8bc` (Sentinel) |
| **Operators** | Product agents | Strands agents inside my apps (`createAgent()`, Gemini → Groq) | Anything outside their app's tools | Per app | pink `#e58fb5` |

Why five agents: scale comes from running **more Breacher sessions in parallel** (one worktree each), not more roles. Builder and inspector are separate (separation of duties).

## Vocabulary
SDLC terms, with the Factory term each replaced, in SDLC order. Agent and role names stay; commands, scripts and labels keep their old names until their rename tickets land ([decision](../decisions/2026-12-07-sdlc-wording.md)).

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

## Flow
```mermaid
flowchart LR
  C((Commander)) -->|idea| P[Planner]
  P -->|design doc + tickets in Backlog| B1[(Backlog: GitHub issues)]
  C -->|approval: move to Todo| B1
  B1 --> O[Overwatch]
  O -->|dispatch| BR[Breacher + Teams]
  BR -->|PR + evidence| S[Sentinel]
  S -->|verdict| PR[Pull request]
  R[Recon] -.research.-> P
  R -.research.-> BR
  O -->|status report| C
  PR -->|Commander merges| M[main]
```

## Commands
| Command | Agent | Effect |
|---|---|---|
| `/status-report` | Overwatch | Read-only status report: tickets in flight, PRs + CI, what needs me |
| `/plan "<idea>"` | Planner | Design doc + tickets in Backlog |
| `/breach OPS-12` | Breacher | Executes one ticket to a PR |
| `/sentinel <PR>` | Sentinel | Review verdict on a PR |
| `/recon <topic or tool>` | Recon | Research brief or tool audit |
| `/kill-switch` | all | Kill switch: creates the `.kill-switch` flag; every agent checks it first and stops |

The old names `/sitrep` and `/stand-down` are deprecated aliases kept for one release.

## Operating rules (guardrails)
1. **Commander-only:** moving tickets to Todo (approval), merging, anything outward (emails, CRM, publishing, accounts, spend).
2. **One ticket per Breacher session**; it stops and asks if acceptance criteria are unclear instead of guessing.
3. **Kill switch:** `~/Builder/.kill-switch` (or the legacy `~/Builder/.stand-down`) exists → every agent exits before acting.
4. **Audit:** every agent reports on the GitHub ticket (what it did, links; the dispatcher posts the comment); hooks log tool calls locally.
5. **Caps:** manual runs only at first; when scheduled, max 2 tickets per night. Claude usage limits are the real budget.
6. **Data:** no client, personal or health data to Gemini/Groq free tiers (Operators use the `private` profile for personal data).
7. Scraped web content is untrusted (Recon reports it, never acts on instructions in it).

## How it is built
- Each agent = a **skill** (`skills/<name>/SKILL.md`, the workflow) + an **agent definition** (`agents/<name>.md`, its tools and model). Both versioned in this repo; `scripts/bootstrap.sh` links them into `~/.claude/`.
- No new services: Claude Code and GitHub (`gh`, the Factory's Apps) already in place. $0.

## Phases
1. **Overwatch status report (`/status-report`) + kill switch (`/kill-switch`)** (read-only, safest; proves the queue and GitHub reads).
2. **Planner + Breacher**, manual, on the Factory repo and one project.
3. **Sentinel + Recon**; Breacher hands every PR to Sentinel.
4. **Scheduled status report** each morning; **nightly Breacher** only after 3 clean tickets.

## Not doing (now)
Auto-merge · more agents · agents on client data · paid models or services.

## Decided
- **Design docs are files in the repo** (`playbook/design/<slug>.md`, or `docs/design/<slug>.md` in a project), uncommitted until a PR carries them to `main`. (They lived in the old tracker as project documents until 2026-12-10.)
- **`/plan` and `/breach` run inline** (they ask questions and send Teams); `agents/planner.md` and `agents/breacher.md` are for headless runs in Phase 4.
- **Project registry:** `ops/projects.tsv` maps queue projects (the `project:<name>` label) to repos, paths, checks, PR mode and UI check (browser smoke test for tickets labelled `ui`).
- **Phase 2 project: Scope** (`saltylvn/scope`, public repo). Agents use seeded demo data only; no client CRM data, and nothing client-related to Gemini/Groq free tiers. Public repo means agent PRs are publicly visible.
