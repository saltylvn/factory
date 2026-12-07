# Builder loop: AI agents that build and report to me ($0)
Two kinds of agent loops:
1. **Builder agents** (Claude Code writes, tests, opens PRs): runs on my existing subscription.
2. **Product agents** (agents inside my apps): Strands + Gemini free tier / Ollama, orchestrated by Inngest. See `agents.md`.

## The loop
Backlog (Linear), I mark "ready"
→ Claude session in its own worktree/branch: spec → code → tests
→ opens PR → `/steward` handles CI and review comments
→ reports to me (push notification / Slack DM / Linear comment) with evidence: test output, PR and CI links
→ I approve the merge.

## Linear conventions (decided 2026-12-04)
- Workspace `saltylvn`, team **OPS** (key renamed SAL → SLTY on 2026-12-04, SLTY → OPS on 2026-12-07; filter by team ID `1efec575-6135-407b-8d49-464ddfd09230`, never by key), one **project per repo**. Main: mesa, frisco, scope, atlas, benchmark, handoff (each linked to its GitHub repo). Also: Builder (the factory), dialed-kitchen, job-hunt.
- Statuses: Backlog → **Todo = Ready** → In Progress → In Review → Done. Only I move issues to Todo.
- Labels: `agent-ok` (agent may take it once in Todo) · `human` (needs me; agents never take it) · type: Feature / Bug / Improvement / Chore.
- Every Ready issue: **Goal** (one sentence) · **Acceptance criteria** (checkable) · **Files/area** · optional Out of scope.
- Agent picks up only `agent-ok` + Todo; branch name = Linear's `gitBranchName`; PR links the issue; agent comments PR, test and CI links, then sets In Review.
- Merge happens on GitHub, by me. Free plan = 250 issues: archive Done/Canceled monthly.
- Reference issue in Linear: SLTY-5.

## Human gates (keep)
Design approval · merge · anything outward (emails, CRM writes, publishing, accounts, spend).

## Autonomy ladder
1. Agent suggests → 2. Agent drafts PR (today) → 3. Auto-merge low-risk changes on green CI (only once tests and evals earn it).

## Tools I already have
Scheduled tasks · `/loop` · background sessions and subagents · worktrees · `/ship`, `/steward` · Remote Control + push notifications · skills (`new-project`, `update-index`, `audit-oss`).

## Guardrails
Permissions allowlist (`/fewer-permission-prompts`) · hooks that log agent actions · one branch per session · nothing pushed to main · product agents: limits, retries owned by Inngest, kill switch.

## Connectors
Use: GitHub (`gh`), Linear, Slack, Notion, Context7, Firecrawl (credits limited), Neon and Vercel (need sign-in via `/mcp`). Add: Ollama for $0 local models.
Trim or scope per project: deprecated Cloudflare bindings server, failing `MCP_DOCKER` and `n8n`, unused Supabase, Product Hunt ads, HubSpot, Figma.
