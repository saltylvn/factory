# Builder workspace

Everything I build lives here. Global defaults are in `~/.claude/CLAUDE.md`; each project's own `CLAUDE.md` overrides them.

## Map
- `projects/` — one folder per project, each its own git repo. Catalog: `projects/INDEX.md`. Also `_templates/`, `_sandbox/`, `_archive/`, `_backups/`.
- `playbook/system-design.md` — the design of this whole system (factory + agent runtime); start here.
- `playbook/` — how I build: `methods/`, `patterns/` (agent loops, multi-agent), `stack/`, `decisions/` (cross-project), `lessons.md`.
- `toolbox/` — vetted open source: `registry.md` (pinned version, license, audit date, verdict), `audits/`, `mcp/`.
- `skills/` — source for my Claude skills; symlink each into `~/.claude/skills/`.

## Rules
- Read playbook files on demand when a task touches them; don't load them all.
- Before adopting a tool, check `toolbox/registry.md`; if it's missing, audit it and add a row.
- After a project lesson or cross-project decision, add it to `playbook/lessons.md` or `playbook/decisions/`.
- `projects/` is gitignored here; never commit project code to this repo.
- `~/engineering-projects` is a compatibility symlink to `projects/`; prefer `~/Builder/projects/...` in new paths.
