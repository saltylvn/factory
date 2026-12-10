# Agents (Special Ops team)

Subagent definitions for the Factory's build team. `bash scripts/bootstrap.sh` links each `*.md` here into `~/.claude/agents/`. Design: `playbook/design/special-ops-team.md`.

| File | Agent name | Skills that run as it |
|---|---|---|
| `overwatch.md` | Overwatch (chief of staff; guard role `overwatch`, read-only on git) | `/status-report` status report (`/kill-switch`, runs inline; it only touches the flag file) |
| `planner.md` | Planner (architect; guard role `planner`, read-only on git) | `/plan` runs inline (it asks the Commander questions); the agent file is for headless runs |
| `breacher.md` | Breacher (builder) | Guarded: `/breach` may run inline (it sends Teams and may ask). Express: only this hooked agent builds; an inline `/breach` refuses (prompt rule, OPS-194) |
| `sentinel.md` | Sentinel (reviewer) | `/sentinel` runs inline; read-only on code (no Write/Edit, no push, merge, close or `gh api`) |
| `sentinel-team.md` | Sentinel Teams (Team Alpha, Team Bravo) | No skill of its own: `/dispatch` starts both in parallel before each review (`skills/sentinel/team.md`); read-only, no Linear writes, no PR review or comment; each run is one dispatch action |
| `recon.md` | Recon (scout) | `/recon` runs inline; read-only (no Write/Edit, installs, `curl`, PRs); Firecrawl use capped by `skills/recon/scripts/credits.sh` |

**Dispatcher:** `/dispatch` (skill only, runs as Overwatch) reads the board, runs `skills/dispatch/scripts/route.sh` (deterministic routing, capped at 2 Breacher and 5 actions per run) and starts the agents above headless. Log: `logs/dispatch.log` (local), mirrored as one `[Overwatch] Dispatch run <line>` comment per run on the Linear log issue (`DISPATCH_LOG_ISSUE` in `ops/dispatch.env`); `budget.sh check` uses the higher of the two counts, so deleting the local log never raises the daily budget, and reports `drift=yes` when they disagree.

Why inline for `/plan`, and for `/breach` in Guarded only (in Express `/breach` runs only as the `breacher` agent, OPS-194): a forked subagent can't ask the Commander questions or send its own subagents (Teams). Least privilege comes from the skill's `disallowed-tools` (no raw `git push` or `gh pr create`, no `gh pr merge`) and the scripts in `skills/breach/scripts/`, which refuse the default branch, dirty trees and tickets outside the registry.

## Models (the ladder)
Each agent's `model:` line is its model. `tests/agent-models.test.sh` lists them, so a change shows as a test diff.
- **Haiku:** research and status (Recon, Overwatch).
- **Sonnet:** building and review slices (Breacher, OPS-253; Sentinel Teams, OPS-246).
- **Opus:** planning and review (Planner, Sentinel).

`ops/factory.json` stages must match these (`scripts/factory-config.sh drift`, check step 11).

Rule: if a Haiku agent gets a task wrong twice, move that agent up one model (edit one line, note it in `playbook/lessons.md`).

## Least privilege
- `tools` is an **allowlist**. Linear tools come from the agent's **own inline MCP server** `linear-<role>` (SLTY-180): HTTP to `https://mcp.linear.app/mcp`, `headersHelper: bash $HOME/Builder/scripts/linear-token.sh <role>` (a short-lived client-credentials token for that role's Linear app user, scopes per `linear-token.sh`). The shared connector (`mcp__8f1ebf74-...`, the Commander's own login) is in every agent's `disallowedTools` and in no allowlist; `tests/duties.test.sh` fails on any other server's Linear tool. `sentinel-team` reads through Sentinel's server and holds read tools only. If a token cannot be minted the agent loses Linear access; it never silently gains the Commander's.
- **Verify the author per role (dry run, once, live):** run the agent on a throwaway ticket (or `claude -p` with the agent file) so it posts one comment, then check `list_comments` shows the role's app user (Linear shows `factory-<role>`) as the author and compare its user id with `linear_app_user_id` in `ops/identities.tsv` (`bash scripts/identity.sh get <role> linear_app_user_id`). Revoke afterwards: `bash scripts/linear-token.sh <role> --revoke`.
- **Rollback:** in each `agents/*.md`, restore the `mcp__8f1ebf74-6986-4ce7-9cf3-55e8686081db__<tool>` names in `tools:`, delete the `mcpServers:` block and the connector entry in `disallowedTools:`, and revert the `own_linear_server` check in `tests/duties.test.sh`.
- **Not covered here:** `/dispatch` runs inline in the Commander's session and still writes through the shared connector. OPS-248 made the `overwatch` token read-only, so dispatch's comments and ticket moves cannot move to an app user until that scope is decided (follow-up ticket).
- **Each allowlist covers its skill, no more:** `tests/agent-tools.test.sh` fails when a skill uses a tool (named, or by rule: Context7, `[Agent]` comments, design doc links, Firecrawl) its agent lacks, or when an agent holds a write tool its skill never uses.
- **Duties are written once:** `playbook/patterns/separation-of-duties.md` holds the duty matrix and a JSON allow/deny block per role; `tests/duties.test.sh` fails when an agent file holds a denied tool, `save_document` outside `planner`, Write/Edit outside `breacher`, a Linear write in `sentinel-team`, or lacks its `agent-guard.sh <role>` hook. Changing the matrix is a Commander decision.
- **Never put `Bash(...)` patterns in an agent's `disallowedTools`:** Claude Code removes the whole Bash tool for that subagent. Command-level blocks live in `scripts/agent-guard.sh`, wired as each agent's `PreToolUse` hook (`bash $HOME/Builder/scripts/agent-guard.sh <role>`); `tests/agent-guard.test.sh` checks both. Matching is broad and fails closed.
- **Breacher writes only in its worktree:** its hook matcher is `Bash|Write|Edit|NotebookEdit`, and the guard allows Write/Edit/NotebookEdit only for paths that resolve (after `..` and symlinks) inside `~/Builder/_worktrees/`. The registry, `logs/` and the Factory checkout are off limits; an unreadable path is blocked.
- **Only Sentinel reviews (OPS-165):** the guard blocks `gh pr review`, review endpoints and `[Sentinel]`-signed bodies (GitHub and Linear `save_comment`) for every other role, blocks review edits for all roles, and blocks every role from changing `ops/dispatch.env` or `ops/risky-paths.txt` in the main checkout. Agents that can `save_comment` route it to the guard with a second matcher, `mcp__.*__save_comment`.
- **Breacher's GitHub identity is the agent App, not the Commander:** `breach-push.sh` and `breach-pr.sh` are its only way to push and open PRs. Each mints a short-lived installation token for GitHub App `factory-builder-agent` (OPS-46) with `skills/breach/scripts/agent-token.sh`: RS256 JWT signed by `openssl` from `~/.config/factory/agent-app.pem`, ids from `~/.config/factory/app.env`, scoped to that one repo with only contents and pull_requests write. No key, no config or an API error means exit 8 and nothing is pushed (fails closed). The push clears every git credential helper and hands the token over only through a throwaway `GIT_ASKPASS` and the command's environment (never the remote URL, git config or argv). It refuses with exit 9, before minting, unless origin's effective push URL (after `insteadOf`, `pushInsteadOf` and `pushurl`) is `https://github.com/<owner/repo>` for the token's repo, and runs with SSH transports disabled and `GIT_SSH*` unset, so it can never fall back to the Commander's SSH key; the PR runs `gh` with `GH_TOKEN`. The guard blocks every role from naming the `.pem`, and blocks Breacher from raw `gh pr create`, `gh auth`, `printenv`/`env`, `$GH_TOKEN`-style references and `security find-*-password`.
- **No agent writes `logs/`:** for every role the guard blocks Bash commands that write a `logs/` path (`>`, `>>`, `tee`, `truncate`, `rm`, `mv`, `cp`); reading stays allowed. `/dispatch` runs inline (no hook), so `budget.sh` still appends the run log.

## Adding an agent
1. `agents/<agent-name>.md` with a tool allowlist.
2. Its skills in `skills/<command>/SKILL.md` with `metadata.team: special-ops`; step 1 must run the kill switch check, `bash ~/Builder/skills/kill-switch/scripts/kill-switch.sh check` (CI enforces this). The frontmatter must be strict YAML: quote any value that contains `: ` (`scripts/lint-frontmatter.sh`).
3. `bash scripts/bootstrap.sh`, then add a label under Agent in Linear.

- Roster, role ids and legacy-name aliases: [playbook/decisions/2026-12-09-agent-roster-and-role-ids.md](../playbook/decisions/2026-12-09-agent-roster-and-role-ids.md) (translation key for old and new names).
