# Skills
Source of my Claude skills. `bash scripts/bootstrap.sh` links them all into `~/.claude/skills/`; one by hand: `ln -s ~/Builder/skills/<name> ~/.claude/skills/<name>`.

Frontmatter must be strict YAML (quote any value that contains `: `); CI checks it with `scripts/lint-frontmatter.sh`.

## Special Ops (agents in `agents/`)
- `/approve OPS-N [OPS-M ...] | all`: the Commander approves tickets (Backlog → Todo); `approve-check.sh` decides which qualify, each gets a `[Commander]` audit comment.
- `/reason OPS-N <slug> [note]`: the Commander records why he was needed on a ticket; `reason.sh` builds the `[Commander] Reason:` line from the list in `playbook/patterns/accountability.md`.
- `/plan <project> <idea>`: Planner turns an idea into a design doc and Backlog tickets.
- `/breach OPS-N`: Breacher builds one approved ticket into a PR with test evidence. Inline in Guarded; in Express only as the hooked `breacher` agent (OPS-194).
- `/sentinel OPS-N`: Sentinel reviews one Breacher PR and posts a signed Round N/3 verdict. `sentinel/team.md` briefs its Teams (Alpha, Bravo).
- `/recon OPS-N`: Recon answers a research request with sourced findings.
- `/dispatch`: reads the board once and hands each ticket to its agent.
- `/status-report`: Overwatch's read-only status report.
- `/kill-switch [off | status | <reason>]`: pauses or resumes every agent; each Special Ops skill runs `kill-switch.sh check` first.
- `sitrep`, `stand-down`: deprecated aliases of `/status-report` and `/kill-switch`, kept for one release. Nothing else may call them (`scripts/alias-refs.sh`).

## Workflow
- `/new-project`: scaffold a new project under `~/Builder/projects`.
- `audit-oss`: audit an open-source tool before adopting it (model-invoked).
- `system-design`: design doc for a new project or major feature; stops for the Commander's approval, never writes code (model-invoked).
- `update-index`: refresh `~/Builder/projects/INDEX.md` (model-invoked).
