# Builder workspace (the Factory)

Everything I build lives here. GitHub: `saltylvn/the-factory` (private). Global defaults are in `~/.claude/CLAUDE.md`; each project's own `CLAUDE.md` overrides them.

## Map
- `projects/` — one folder per project, each its own git repo. Catalog: `projects/INDEX.md`. Also `_templates/`, `_sandbox/`, `_archive/`, `_backups/`.
- `playbook/system-design.md` — the design of this whole system (factory + agent runtime); start here.
- `playbook/` — how I build: `methods/`, `patterns/` (agent loops, multi-agent), `stack/`, `decisions/` (cross-project), `lessons.md`.
- `playbook/patterns/usage-efficiency.md` — model ladder, sessions, CLAUDE.md budget, where each kind of memory lives.
- `toolbox/` — vetted open source: `registry.md` (pinned version, license, audit date, verdict), `audits/`, `mcp/`.
- `skills/` — source for my Claude skills; `bash scripts/bootstrap.sh` links them into `~/.claude/skills/`.
- `agents/` — Special Ops subagents (Overwatch, …); `ops/projects.tsv` — project registry (project → repo, local path, checks); Overwatch and Breacher read it.
- `_worktrees/` — Breacher's isolated worktrees (gitignored); remove after the PR merges.
- `scripts/` — `bootstrap.sh` (machine setup, idempotent), `check.sh` (same checks as CI).

## Rules
- Changes to this repo go through a branch and PR; run `bash scripts/check.sh` first.
- Before filing or building a ticket, ask: does this make a product ticket ship faster or safer? If not, cut it (build plan, section 3).
- The agent kit's source of truth is `projects/_templates/starter/src/agents/`; mirror changes to the pilot.
- Read playbook files on demand when a task touches them; don't load them all.
- Before adopting a tool, check `toolbox/registry.md`; if it's missing, audit it and add a row.
- After a project lesson or cross-project decision, add it to `playbook/lessons.md` or `playbook/decisions/`.
- `projects/` is gitignored here; never commit project code to this repo.
- `~/engineering-projects` is a compatibility symlink to `projects/`; prefer `~/Builder/projects/...` in new paths.

## Shared context (every session and agent)
Facts every agent needs and the generated code map (`scripts/codemap.sh`; design `playbook/design/shared-context.md`):
@AGENTS.md
