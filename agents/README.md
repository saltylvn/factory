# Agents (Special Ops team)

Subagent definitions for the Factory's build team. `bash scripts/bootstrap.sh` links each `*.md` here into `~/.claude/agents/`. Design: `playbook/design/special-ops-team.md`.

| File | Agent name | Skills that run as it |
|---|---|---|
| `overwatch.md` | Overwatch (chief of staff; guard role `overwatch`, read-only on git) | `/status-report` status report (`/kill-switch`, runs inline; it only touches the flag file) |
| `planner.md` | Planner (architect; guard role `planner`, read-only on git) | `/plan` runs inline (it asks the Commander questions); the agent file is for headless runs |
| `breacher.md` | Breacher (builder) | Guarded: `/breach` may run inline (it sends Teams and may ask). Express: only this hooked agent builds; an inline `/breach` refuses (prompt rule, OPS-194) |
| `sentinel.md` | Sentinel (reviewer) | `/sentinel` runs inline; read-only on code (no Write/Edit, no push, merge, close or `gh api`) |
| `sentinel-team.md` | Sentinel Teams (Team Alpha, Team Bravo) | No skill of its own: `/dispatch` starts both in parallel before each review (`skills/sentinel/team.md`); read-only, no queue writes, no PR review or comment; each run is one dispatch action |
| `recon.md` | Recon (scout) | `/recon` runs inline; read-only (no Write/Edit, installs, `curl`, PRs); Firecrawl use capped by `skills/recon/scripts/credits.sh` |

**Dispatcher:** `/dispatch` (skill only, runs as Overwatch) reads the board, runs `skills/dispatch/scripts/route.sh` (deterministic routing, capped at 2 Breacher and 5 actions per run) and starts the agents above headless. Log: `logs/dispatch.log` (local), mirrored as one `[Overwatch] Dispatch run <line>` comment per run on the dispatch log issue of the work queue (`DISPATCH_LOG_ISSUE` in `ops/dispatch.env`); `budget.sh check` uses the higher of the two counts, so deleting the local log never raises the daily budget, and reports `drift=yes` when they disagree.

Why inline for `/plan`, and for `/breach` in Guarded only (in Express `/breach` runs only as the `breacher` agent, OPS-194): a forked subagent can't ask the Commander questions, send its own subagents (Teams) or write the work queue. Least privilege comes from the skill's `disallowed-tools` (no raw `git push` or `gh pr create`, no `gh pr merge`) and the scripts in `skills/breach/scripts/`, which refuse the default branch, dirty trees and tickets outside the registry.

## Models (the ladder)
Each agent's `model:` line is its model. `tests/agent-models.test.sh` lists them, so a change shows as a test diff.
- **Haiku:** research and status (Recon, Overwatch).
- **Sonnet:** building and review slices (Breacher, OPS-253; Sentinel Teams, OPS-246).
- **Opus:** planning and review (Planner, Sentinel).

`ops/factory.json` stages must match these (`scripts/factory-config.sh drift`, check step 11).

Rule: if a Haiku agent gets a task wrong twice, move that agent up one model (edit one line, note it in `playbook/lessons.md`).

## Least privilege
- `tools` is an **allowlist**.
- **No subagent writes the work queue.** It reads with `queue-github.sh show|trail|snapshot|tickets` (GET only) and ends its report with `QUEUE move` / `QUEUE comment` lines; the caller (`/dispatch`, or the Commander's session for an inline skill) applies them with `queue-github-write.sh`, which runs as the Dispatcher App. The guard blocks every command that names that script, for every role (`playbook/patterns/agent-comms.md`).
- **Each allowlist covers its skill, no more:** `tests/agent-tools.test.sh` fails when a skill uses a tool its agent lacks, or when an agent holds a write tool its skill never uses.
- **Duties are written once:** `playbook/patterns/separation-of-duties.md` holds the duty matrix and a JSON allow/deny block per role; `tests/duties.test.sh` fails when an agent file holds a denied tool, Write/Edit outside `breacher`, or lacks its `agent-guard.sh <role>` hook. Changing the matrix is a Commander decision.
- **Never put `Bash(...)` patterns in an agent's `disallowedTools`:** Claude Code removes the whole Bash tool for that subagent. Command-level blocks live in `scripts/agent-guard.sh`, wired as each agent's `PreToolUse` hook (`bash $HOME/Builder/scripts/agent-guard.sh <role>`); `tests/agent-guard.test.sh` checks both. Matching is broad and fails closed.
- **Breacher writes only in its worktree:** its hook matcher is `Bash|Write|Edit|NotebookEdit`, and the guard allows Write/Edit/NotebookEdit only for paths that resolve (after `..` and symlinks) inside `~/Builder/_worktrees/`. The registry, `logs/` and the Factory checkout are off limits; an unreadable path is blocked.
- **Only Sentinel reviews (OPS-165):** the guard blocks `gh pr review`, review endpoints and `[Sentinel]`-signed bodies for every other role, blocks review edits for all roles, and blocks every role from changing `ops/dispatch.env` or `ops/risky-paths.txt` in the main checkout. Queue comments are posted by the caller, who never posts a body signed for another agent (`agent-comms.md`).
- **Sentinel's GitHub identity is the Sentinel App, not the Commander (SLTY-179):** `skills/sentinel/scripts/review.sh <repo> <pr> <head-sha>` is its only way to post a verdict. It checks that line 1 of the body is a round line, mints a short-lived token for GitHub App `factory-sentinel-agent` (`scripts/app-token.sh sentinel`: contents read, pull_requests write, this script as the only allowed caller) and files one comment review on the commit that was reviewed, with gh in a clean environment. A push during the review leaves the verdict stale; it never lands on unread code. The guard blocks raw `gh pr review` for every role, Sentinel included, and blocks every other role from naming the script. That block is a text match, like the ship scripts': a script file an agent writes and runs is not seen, and a glob in the folder names can still spell the script (issue #124). The script itself looks nothing up on the caller's PATH but gh (builtins only, a fixed PATH for gh outside tests) and gives gh a root-owned empty config folder, so a shim or a planted gh config cannot redirect the token. `tests/sentinel-review.test.sh` covers the script.
- **Breacher's GitHub identity is the agent App, not the Commander:** `breach-push.sh` and `breach-pr.sh` are its only way to push and open PRs. Each mints a short-lived installation token for GitHub App `factory-builder-agent` (OPS-46) with `skills/breach/scripts/agent-token.sh`: RS256 JWT signed by `openssl` from `~/.config/factory/agent-app.pem`, ids from `~/.config/factory/app.env`, scoped to that one repo with only contents and pull_requests write. No key, no config or an API error means exit 8 and nothing is pushed (fails closed). The push clears every git credential helper and hands the token over only through a throwaway `GIT_ASKPASS` and the command's environment (never the remote URL, git config or argv). It refuses with exit 9, before minting, unless origin's effective push URL (after `insteadOf`, `pushInsteadOf` and `pushurl`) is `https://github.com/<owner/repo>` for the token's repo, and runs with SSH transports disabled and `GIT_SSH*` unset, so it can never fall back to the Commander's SSH key; the PR runs `gh` with `GH_TOKEN`. The guard blocks every role from naming the `.pem`, and blocks Breacher from raw `gh pr create`, `gh auth`, `printenv`/`env`, `$GH_TOKEN`-style references and `security find-*-password`.
- **No agent writes `logs/`:** for every role the guard blocks Bash commands that write a `logs/` path (`>`, `>>`, `tee`, `truncate`, `rm`, `mv`, `cp`); reading stays allowed. `/dispatch` runs inline (no hook), so `budget.sh` still appends the run log.

## Adding an agent
1. `agents/<agent-name>.md` with a tool allowlist.
2. Its skills in `skills/<command>/SKILL.md` with `metadata.team: special-ops`; step 1 must run the kill switch check, `bash ~/Builder/skills/kill-switch/scripts/kill-switch.sh check` (CI enforces this). The frontmatter must be strict YAML: quote any value that contains `: ` (`scripts/lint-frontmatter.sh`).
3. `bash scripts/bootstrap.sh`.

- Roster, role ids and legacy-name aliases: [playbook/decisions/2026-12-09-agent-roster-and-role-ids.md](../playbook/decisions/2026-12-09-agent-roster-and-role-ids.md) (translation key for old and new names).
