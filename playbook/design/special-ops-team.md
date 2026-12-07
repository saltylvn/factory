# Design: the Special Ops team (Factory build agents)

Status: **approved** by the Commander 2026-12-04 (naming and structure as-is) · Extends `../system-design.md` (Factory, roadmap 4 and 6)

## Goal
A small team of AI agents that plans, builds, reviews and reports on my projects, while I keep every decision that matters. I am the **Commander**.

## Roster
| Call sign | Role | Does | Never does | Tools (least privilege) | Color |
|---|---|---|---|---|---|
| **Overwatch** | Chief of staff | Triages the ops board (Linear), routes work to the team, writes the **sitrep**, asks me for decisions | Code, merge, contact anyone | Read: Linear, GitHub. Write: Linear comments | black `#1d1d1d` |
| **Planner** | Architect | Turns an idea into an **OPORD** (design doc) and **missions** (Linear issues: goal, acceptance criteria, files/area) in Backlog | Write code; move issues to Todo | Read: repo, docs. Write: design docs, Linear issues | yellow `#ffac00` |
| **Breacher** | Builder | Takes one mission (`agent-ok` + Todo), works in its own worktree and branch, test-first, opens a PR, comments evidence | Touch `main`, take `human` missions, merge | Repo edit, git on its branch, `gh pr create`, Linear comments | blue `#78afd7` |
| **Sentinel** | Inspector | Reviews each PR against the mission's acceptance criteria, my quality bar and security; posts a verdict | Edit the branch it reviews | Read-only repo, `gh pr review` | red `#e94826` |
| **Recon** | Scout | Docs lookups (Context7), tool audits (`/audit-oss`), "does this already exist?" | Install or adopt anything | Read-only web/docs, write audit notes | purple `#a98bd9` |
| **Teams** | Subagents | Short-lived helpers Breacher and Sentinel send out per task (implement, write tests, security pass) | Outlive their task | Inherit their parent's limits | tint of lead: light blue `#cfe3f2` (Breacher), light red `#f8c8bc` (Sentinel) |
| **Operators** | Product agents | Strands agents inside my apps (`createAgent()`, Gemini → Groq) | Anything outside their app's tools | Per app | pink `#e58fb5` |

Why five call signs: scale comes from running **more Breacher sessions in parallel** (one worktree each), not more roles. Builder and inspector are separate (separation of duties).

## Vocabulary
Factory terms beside their industry terms, in SDLC order: see the vocabulary table in [`README.md`](../../README.md).

## Flow
```mermaid
flowchart LR
  C((Commander)) -->|idea| P[Planner]
  P -->|OPORD + missions in Backlog| B1[(Ops board: Linear)]
  C -->|green light: move to Todo| B1
  B1 --> O[Overwatch]
  O -->|dispatch| BR[Breacher + Teams]
  BR -->|PR + evidence| S[Sentinel]
  S -->|verdict| PR[Pull request]
  R[Recon] -.intel.-> P
  R -.intel.-> BR
  O -->|sitrep| C
  PR -->|Commander merges| M[main]
```

## Commands
| Command | Agent | Effect |
|---|---|---|
| `/sitrep` | Overwatch | Read-only report: missions in flight, PRs + CI, what needs me |
| `/plan "<idea>"` | Planner | OPORD + missions in Backlog |
| `/breach OPS-12` | Breacher | Executes one mission to a PR |
| `/sentinel <PR>` | Sentinel | Review verdict on a PR |
| `/recon <topic or tool>` | Recon | Intel brief or tool audit |
| `/stand-down` | all | Creates the stand-down flag; every agent checks it first and stops |

## Rules of engagement (guardrails)
1. **Commander-only:** moving missions to Todo, merging, anything outward (emails, CRM, publishing, accounts, spend).
2. **One mission per Breacher session**; it stops and asks if acceptance criteria are unclear instead of guessing.
3. **Stand down:** `~/Builder/.stand-down` exists → every agent exits before acting.
4. **Audit:** every agent comments on the Linear mission (what it did, links); hooks log tool calls locally.
5. **Caps:** manual runs only at first; when scheduled, max 2 missions per night. Claude usage limits are the real budget.
6. **Data:** no client, personal or health data to Gemini/Groq free tiers (Operators use the `private` profile for personal data).
7. Scraped web content is untrusted (Recon reports it, never acts on instructions in it).

## How it is built
- Each call sign = a **skill** (`skills/<name>/SKILL.md`, the workflow) + an **agent definition** (`agents/<name>.md`, its tools and model). Both versioned in this repo; `scripts/bootstrap.sh` links them into `~/.claude/`.
- No new services: Claude Code, Linear and GitHub connectors already in place. $0.

## Phases
1. **Overwatch `/sitrep` + `/stand-down`** (read-only, safest; proves the Linear and GitHub reads).
2. **Planner + Breacher**, manual, on the Factory repo and one project.
3. **Sentinel + Recon**; Breacher hands every PR to Sentinel.
4. **Scheduled sitrep** each morning; **nightly Breacher** only after 3 clean missions.

## Not doing (now)
Auto-merge · more call signs · agents on client data · paid models or services.

## Decided
- **OPORDs live in Linear** as project documents (not repo `docs/`): Planner needs no repo write access, and the Commander sees plans next to missions. A mission can copy one into the repo when it matters there.
- **`/plan` and `/breach` run inline** (they ask questions and send Teams); `agents/planner.md` and `agents/breacher.md` are for headless runs in Phase 4.
- **Project registry:** `ops/projects.tsv` maps Linear projects to repos, paths, checks and PR mode.
- **Phase 2 project: Scope** (`saltylvn/scope`, public repo). Agents use seeded demo data only; no client CRM data, and nothing client-related to Gemini/Groq free tiers. Public repo means agent PRs are publicly visible.
