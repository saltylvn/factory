# Agents (Special Ops team)

Subagent definitions for the Factory's build team. `bash scripts/bootstrap.sh` links each `*.md` here into `~/.claude/agents/`. Design: `playbook/design/special-ops-team.md`.

| File | Call sign | Skills that run as it |
|---|---|---|
| `overwatch.md` | Overwatch (chief of staff) | `/sitrep` (`/stand-down` runs inline; it only touches the flag file) |
| `planner.md` | Planner (architect) | `/plan` runs inline (it asks the Commander questions); the agent file is for headless runs |
| `breacher.md` | Breacher (builder) | `/breach` runs inline (it sends Teams and may ask); the agent file is for headless runs |
| `sentinel.md` | Sentinel (reviewer) | `/sentinel` runs inline; read-only on code (no Write/Edit, no push, merge, close or `gh api`) |
| `recon.md` | Recon (scout) | `/recon` runs inline; read-only (no Write/Edit, installs, `curl`, PRs); Firecrawl use capped by `skills/recon/scripts/credits.sh` |

Why inline for `/plan` and `/breach`: a forked subagent can't ask the Commander questions or send its own subagents (Teams). Least privilege comes from the skill's `disallowed-tools` (no raw `git push`, no `gh pr merge`) and the scripts in `skills/breach/scripts/`, which refuse the default branch, dirty trees and missions outside the registry.

## Least privilege
- `tools` is an **allowlist**. Linear tools are named by this machine's connector id (`mcp__8f1ebf74-...`). On a new machine or account, update the ids (`/mcp` shows them) or the agent loses Linear access; it will not silently gain write access.
- `Bash` is allowed for `gh` reads and Factory scripts; the "read-only" rule for Bash is enforced by the agent's instructions and the skill's scripts, not by the tool list. A permission rule (`Bash(gh pr list:*)`) is the next hardening step.

## Adding an agent
1. `agents/<call-sign>.md` with a tool allowlist.
2. Its skills in `skills/<command>/SKILL.md` with `metadata.team: special-ops`; step 1 must run the stand-down check (CI enforces this).
3. `bash scripts/bootstrap.sh`, then add a label under Agent in Linear.
