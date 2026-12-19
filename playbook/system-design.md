# System design: Builder (software factory + agent runtime)

Status: design approved 2026-12-04; Factory v1.0 shipped 2026-12-11 as built and locally verified ([build plan](build-plan.md)) · Owner: me · Budget: $0 (Claude Code subscription is the only paid tool)

## Goal
Build more, faster, with AI agents doing the work and reporting to me, while I keep the decisions: design approval, merge, and anything outward-facing.

## Two systems, one workspace

```mermaid
flowchart LR
  subgraph Factory["1. Software factory (builds my projects)"]
    PL[Planner<br/>design doc + tickets] --> BL[Work queue: GitHub issues<br/>state labels]
    BL -->|I approve| DS{{Dispatch<br/>tested scripts decide}}
    DS --> BR[Builder<br/>own worktree + branch, tests first]
    BR -->|PR + evidence| PR[Pull request + CI]
    PR --> SE[Sentinel review<br/>max 3 rounds]
    SE -->|I merge| MG[main]
    GD[Guard hook + one identity per role] -.-> BR
    GD -.-> SE
  end
  subgraph Runtime["2. Agent runtime (inside each product)"]
    IN[Inngest workflow<br/>orchestrator, retries, kill switch] --> AG["Strands agent via createAgent()"]
    AG --> MR{ModelRouter}
    MR -->|primary| GM[Gemini free tier]
    MR -->|fallback| GQ[Groq gpt-oss-120b]
    AG --> TL[Tools: adapters, DuckDB, MCP]
    AG --> HK[Hooks: audit log, cost cap]
    HK --> DB[(Neon: state + traces)]
  end
  Factory -. builds and ships .-> Runtime
  KB[(~/Builder: playbook, toolbox, skills, templates)] -. read on demand .-> Factory
```

## Components

| Component | Role | Lives in | Status |
|---|---|---|---|
| Workspace knowledge | Playbook, registry, decisions, lessons | `~/Builder/playbook`, `~/Builder/toolbox` | Done |
| Skills | Pipeline: `plan`, `approve`, `breach`, `sentinel`, `recon`, `dispatch`, `status-report`, `kill-switch`. Workspace: `new-project`, `update-index`, `audit-oss`, `system-design` | `~/Builder/skills` → `~/.claude/skills` | Done |
| Builder agents | Hooked subagents (Planner, Breacher, Sentinel and its Teams, Recon, Overwatch), one worktree per ticket, a guard on every tool call | `agents/`, `scripts/agent-guard.sh` | Done (v1.0) |
| Reports | `/status-report` and the War Room (read-only view on GitHub data); alerts for four events are designed, not wired (`runbooks.md`) | `skills/status-report`, `saltylvn/the-war-room` | Reports done; alerts in v2.0 |
| Backlog | GitHub issues in `saltylvn/the-factory` (ids `GH-<n>`): state and project are labels, Todo = Ready, `agent-ok` / `human` labels; read and written through the queue interface (`patterns/queue-interface.md`). Moved from the old tracker on 2026-12-10 | GitHub (free) | Live since 2026-12-10 (phase 6) |
| Agent factory | `createAgent()`: model chain by profile, limits, retries=1, printer off, hooks, kill switch | `_templates/starter/src/agents/` (pilot in `_sandbox/strands-pilot`) | In starter; evals harness built; not yet run live |
| Models | Gemini (primary), Groq (fallback) | `createAgent()` config | Keys pending |
| Orchestrator | Inngest: one step per agent invocation, owns retries | Each project | Existing pattern |
| Analytics tool | DuckDB in-process, locked down for model-written SQL | Each project | Verified in pilot |
| Hosting | Vercel default; Amplify Basic for static React | Each project | Amplify gated on no-card signup |

## Key decisions (details in `decisions/`)
- **The SDLC is the core method.** Every ticket runs Plan → Approve → Build → Review → Merge → Done (planning/design, sign-off, implementation, testing/review, release, maintenance). Agents do the stages; the Commander holds approval and merge. War Room shows the loop.
- **Two modes: Guarded and Express.** Guarded (human-in-the-loop) is the default: the Commander approves and merges everything. Express (human-on-the-loop) auto-approves and auto-merges low-risk work by policy as code (`risk-check.sh`, `merge-gate.sh`); risky changes still go to the Commander; anything unreadable fails closed to Guarded. Rules: `patterns/modes.md`; decision: `decisions/2026-12-09-guarded-express-modes.md`.
- **The Factory runs locally, by design.** Agents, scripts and identity keys run on one dedicated, always-on Mac; GitHub holds the record and the proof. No cloud pipeline is planned (`decisions/2026-12-17-local-only-by-design.md`).
- **Claude Code builds; free models run products.** Free API models are too weak for multi-file coding; Claude Code is already paid.
- **Strands only for real agent loops** (model chooses tools over several steps). Single judgments use one structured call. Rules before AI.
- **Inngest orchestrates, Strands runs the loop.** Strands retries off; Inngest owns retries, pacing and the kill switch.
- **Fallback chain over one provider**, to survive free-tier rate limits.
- **Copy the agent kit into projects; extract a package after 3 uses** (rule of three).

## Guardrails
- **Human gates:** design approval · merge (in Express, risky merges only) · outward actions (emails, CRM writes, publishing, accounts, spend).
- **Autonomy ladder:** suggest → draft PR → PR with Sentinel review (Guarded, today) → auto-merge low-risk PRs through the merge gate (Express; built, off until its preconditions land).
- **Merge alert (detective, GitHub Free):** flag any merge not made by the Commander that lacks the `Merged-by: merge-gate` trailer (`patterns/modes.md`).
- **Cost:** every invoke has `limits` (turns, tokens); never a string model (= paid Bedrock); track free-tier usage and stop near limits.
- **Data:** no client, personal or health data on free tiers (Gemini free trains on prompts).
- **Security:** least privilege per agent and connector; secrets in `.env` (gitignored, mode 600); scraped content is untrusted.
- **Quality:** every agent ships with evals (5–10 cases in CI); every agent action logged.

## Failure handling
| Failure | Behavior |
|---|---|
| Gemini 429 / error | Router switches to Groq once (`maxSwitches: 1`) |
| Both providers fail | Agent throws; Inngest retries with backoff; alert after N failures |
| Loop runs long | `limits.turns` / `totalTokens` stop it; result has `stopReason` |
| Bad model output | Zod validation fails → retry once → mark for human review |
| Runaway agents | Kill switch flag checked in `createAgent()` before each invoke |

## Cost
$0: Claude Code subscription (already paid), Gemini + Groq free tiers, Inngest/Neon/Vercel free tiers, DuckDB and Strands open source. Real limit: Claude Code usage limits and free-tier rate limits.

## Not doing (now)
AWS Athena, Bedrock, paid models, Ollama (8 GB Mac), auto-merge outside the merge gate, GitHub branch protection (not on Free for private repos), Hono (later), n8n server, Docker Desktop (Colima if needed).

## Roadmap
1. Run pilot with Gemini + Groq keys.
2. Eval harness for the pilot.
3. Extract `createAgent()` + evals into the starter template.
4. Morning build report (scheduled task → GitHub comment + push).
5. First real use: job-hunt (agents-as-tools), after its design review.
6. ~~Backlog → PR loop with GitHub issues.~~ Done 2026-12-11 (Factory v1.0). Next: the v2.0 proofs (`runbooks.md`, R5), then the first product ticket.
7. ~~Back up `~/Builder` to a private GitHub repo.~~ Done 2026-12-04: `saltylvn/the-factory`, CI on every PR.

## Resolved
- Backlog: GitHub issues since 2026-12-10 (the work queue is an interface; the old tracker hit its free issue limit and was removed: `decisions/2026-12-10-github-system-of-record.md`). Conventions in `patterns/builder-loop.md`.

## Open questions
- Does AWS signup need a card (gates Amplify)?
- ~~Slack DM or Notion for reports?~~ Decided 2026-12-04: ticket comments + push; agents talk on the ticket (`patterns/agent-comms.md`), no Slack. (The old tracker until 2026-12-10, GitHub issues since.)
