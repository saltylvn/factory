# Builder loop: AI agents that build and report to me ($0)
Two kinds of agent loops:
1. **Builder agents** (Claude Code writes, tests, opens PRs): runs on my existing subscription.
2. **Product agents** (agents inside my apps): Strands + Gemini free tier / Ollama, orchestrated by Inngest. See `agents.md`.

## The loop
Backlog (GitHub issues), I mark "ready"
→ Claude session in its own worktree/branch: spec → code → tests
→ opens PR → `/steward` handles CI and review comments
→ reports to me (push notification / Slack DM / GitHub comment) with evidence: test output, PR and CI links
→ I approve the merge.

## Queue conventions (decided 2026-12-04; the queue moved to GitHub issues on 2026-12-10)
- The queue is the open issues of `saltylvn/the-factory`, ids `GH-<n>`, one **project per repo** as a `project:<name>` label (a row of `ops/projects.tsv`; each linked to its GitHub repo). Data model and rules: `queue-interface.md`.
- States (a `state:*` label; Done is a closed issue): Backlog → **Todo = Ready** → In Progress → In Review → Done. Only I move issues to Todo.
- Labels: `agent-ok` (agent may take it once in Todo) · `human` (needs me; agents never take it) · type: Feature / Bug / Improvement / Chore.
- Every Ready issue: **Goal** (one sentence) · **Acceptance criteria** (checkable) · **Files/area** · optional Out of scope.
- Agent picks up only `agent-ok` + Todo; branch `saltylvn/gh-<n>-<slug>`; the PR body cites `GH-<n>`; the agent reports PR, test and CI links, then the ticket goes to In Review (the dispatcher applies the move).
- Merge happens on GitHub, by me.

## Human gates (keep)
Design approval · merge · anything outward (emails, CRM writes, publishing, accounts, spend).

## Autonomy ladder
1. Agent suggests → 2. Agent drafts PR (today) → 3. Auto-merge low-risk changes on green CI (only once tests and evals earn it).

## Tools I already have
Scheduled tasks · `/loop` · background sessions and subagents · worktrees · `/ship`, `/steward` · Remote Control + push notifications · skills (`new-project`, `update-index`, `audit-oss`).

## Guardrails
Permissions allowlist (`/fewer-permission-prompts`) · hooks that log agent actions · one branch per session · nothing pushed to main · product agents: limits, retries owned by Inngest, kill switch.

## Connectors
Use: GitHub (`gh`), Slack, Notion, Context7, Firecrawl (credits limited), Neon and Vercel (need sign-in via `/mcp`). Add: Ollama for $0 local models.
Trim or scope per project: deprecated Cloudflare bindings server, failing `MCP_DOCKER` and `n8n`, unused Supabase, Product Hunt ads, HubSpot, Figma.
