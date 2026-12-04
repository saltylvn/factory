# Agents (Special Ops team)

Subagent definitions for the Factory's build team. `bash scripts/bootstrap.sh` links each `*.md` here into `~/.claude/agents/`. Design: `playbook/design/special-ops-team.md`.

| File | Call sign | Skills that run as it |
|---|---|---|
| `overwatch.md` | Overwatch (chief of staff) | `/sitrep` (`/stand-down` runs inline; it only touches the flag file) |

## Least privilege
- `tools` is an **allowlist**. Linear tools are named by this machine's connector id (`mcp__8f1ebf74-...`). On a new machine or account, update the ids (`/mcp` shows them) or the agent loses Linear access; it will not silently gain write access.
- `Bash` is allowed for `gh` reads and Factory scripts; the "read-only" rule for Bash is enforced by the agent's instructions and the skill's scripts, not by the tool list. A permission rule (`Bash(gh pr list:*)`) is the next hardening step.

## Adding an agent
1. `agents/<call-sign>.md` with a tool allowlist.
2. Its skills in `skills/<command>/SKILL.md` with `metadata.team: special-ops`; step 1 must run the stand-down check (CI enforces this).
3. `bash scripts/bootstrap.sh`, then add a label under Agent in Linear.
