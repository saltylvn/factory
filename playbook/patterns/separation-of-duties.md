# Separation of duties (the duty matrix)

Source: design doc "Separation of duties and autonomous-approval insight" (3.1). This file is the one written copy of the matrix; `tests/duties.test.sh` reads the JSON block below and fails CI when an agent definition holds a tool its duty does not allow.

## The rule
**No role approves or merges its own output, and no role can change a control that constrains it.**

Patterns at work:
- **Separation of duties**: the person or agent who makes a thing is not the one who approves or ships it.
- **Maker-checker**: a second, different role (or a script that caps both scores) confirms the maker's work. Planner scores readiness; a script and a second score check it. Breacher builds; Sentinel reviews.
- **Least privilege**: each agent file's `tools:` is an allowlist of only what its skill needs.

**Changing the matrix is a Commander decision.** Edit this file, the JSON block and the agent files only in a PR the Commander merges. Agents never change it.

## Matrix
Each entry is marked **live** (on main today) or **planned** (with its ticket, or "no ticket yet"). Do not present a planned control as enforcement; flip the mark in the same PR that lands it.

| Duty | May do it | May never | Enforced by (prevent, then detect) |
| -- | -- | -- | -- |
| Plan: design docs, tickets | Planner, Commander | Breacher, Sentinel, Recon, Overwatch | **live** Allowlist: `save_document` only in `planner.md` (`tests/duties.test.sh`). **planned (OPS-175)** Identity: Planner's own Linear app. |
| Score readiness (maker) | Planner | everyone else | **planned (OPS-173)** Guard (MCP): block a `save_issue` with a `**Readiness:**` line for every role but Planner. **planned** Detect: later description edits by a non-Planner hold the ticket (no ticket yet). |
| Check readiness (checker) | A readiness check script (not written yet), Sentinel's readiness check (Express) | Planner | **live** `auto-approve.sh` records the scope hash at approval (OPS-140). **planned** A second score from a different role, capped by script, from the right actor ids (no ticket yet). |
| Approve to build (Backlog to Todo) | Commander (`/approve`, Linear UI); `auto-approve.sh` in Express | Planner, Breacher, Sentinel, Recon | **planned (OPS-173)** Guard (MCP): block `save_issue` to Todo for every agent role. **planned (Decisions 2, no ticket yet)** `route.sh` builds a Todo ticket only with approval evidence (decision record). |
| Build: commit, push, open PR | Breacher | all others | **live** Allowlist: Write/Edit only in `breacher.md` (`tests/duties.test.sh`). **live** Identity: Breacher App key (`breach-push.sh`, `breach-pr.sh`). **live** Guard: worktree-only writes. **planned (OPS-167)** Detect: commit author is the Breacher App. |
| Review: the verdict | Sentinel | Breacher (and everyone) | **live** GitHub native: the PR author cannot approve its own PR. **live** Script: `merge-gate.sh` counts only reviews by the login in `ops/dispatch.env`, on the head commit. **planned (OPS-175)** Identity: Sentinel's own GitHub App. **live** Guard: only Sentinel posts reviews or `[Sentinel]` comments (#63). OPS-165 now covers only the `ops/dispatch.env` and `ops/risky-paths.txt` write block (see Change safety controls). |
| Review slices | Sentinel Teams (report only to Sentinel) | any Linear write | **live** Allowlist: `sentinel-team.md` holds no `save_*` tool (`tests/duties.test.sh`). |
| Score merge confidence | Sentinel proposes; a script caps it from facts | Breacher | **planned (OPS-152)** Confidence scoring and caps. **planned** Verifier re-reads the review on GitHub (no ticket yet). |
| Merge | `merge-gate.sh` (Express); Commander otherwise | every agent | **live** Script: `merge-gate.sh` auto-merges only when all its checks pass. **planned (OPS-175)** Identity: a Merger App key minted only for `merge-gate.sh`. **planned** Guard: block `gh pr merge` and `gh api` writes for a dispatcher role (ticket to follow). **planned** Detect: attest job on main (no ticket yet). |
| Change runtime settings (Factory settings doc) | Commander | all agents | **live** Scope: only `planner.md` holds a Linear document-write tool (`tests/duties.test.sh`; skills disallow it, `tests/agent-tools.test.sh`). **planned (OPS-173)** Guard (MCP): Planner blocked on the settings doc id. |
| Change safety controls (guard, gates, `ops/*`, `agents/*.md`, `.github/*`) | Commander, by merging a PR | auto-merge never; agents never on disk | **live** Script: risky paths never auto-merge (`ops/risky-paths.txt`, `risk-check.sh`). **live** Risky paths cover the safety checks themselves (OPS-169, #74). **planned (OPS-165)** Guard: on-disk writes to `ops/dispatch.env` and `ops/risky-paths.txt` blocked (the guard does not block them today). |
| Kill switch | Commander; scripts may pause | agents turning it off | **live** Guard: no role writes `logs/` through Bash. **planned (OPS-237)** Guard: no role removes `.kill-switch` or `.stand-down`; the guard does not protect them today. **live** Skill: `/kill-switch` is Commander-run. |

## Machine-readable duties
Tool names are short names (the part after `mcp__<server>__`). Patterns are shell globs. A role's `tools:` may hold only tools matching `allow`, and nothing matching `deny`. The lint also enforces, beyond this block: only `planner` holds `save_document`; only `breacher` holds Write/Edit; `sentinel-team` holds no `save_*` tool; every agent file wires `PreToolUse` to `agent-guard.sh <role>`.

```json
{
  "breacher": {
    "allow": ["Bash", "Read", "Edit", "Write", "Grep", "Glob", "get_issue", "save_issue", "save_comment", "list_comments", "get_document"],
    "deny": ["save_document", "PushNotification", "firecrawl_*"]
  },
  "sentinel": {
    "allow": ["Bash", "Read", "Grep", "Glob", "get_issue", "save_issue", "save_comment"],
    "deny": ["Write", "Edit", "NotebookEdit", "save_document", "firecrawl_*"]
  },
  "sentinel-team": {
    "allow": ["Bash", "Read", "Grep", "Glob", "get_issue", "list_comments"],
    "deny": ["Write", "Edit", "NotebookEdit", "save_*"]
  },
  "recon": {
    "allow": ["Bash", "Read", "Grep", "Glob", "resolve-library-id", "query-docs", "firecrawl_search", "firecrawl_scrape", "get_issue", "save_issue", "save_comment", "list_comments"],
    "deny": ["Write", "Edit", "NotebookEdit", "save_document"]
  },
  "overwatch": {
    "allow": ["Bash", "Read", "Grep", "Glob", "PushNotification", "list_issues", "get_issue", "list_comments"],
    "deny": ["Write", "Edit", "NotebookEdit", "save_*", "firecrawl_*"]
  },
  "planner": {
    "allow": ["Bash", "Read", "Grep", "Glob", "list_issues", "get_issue", "save_issue", "save_document", "list_projects", "list_issue_labels", "list_documents", "get_document", "save_comment", "resolve-library-id", "query-docs"],
    "deny": ["Write", "Edit", "NotebookEdit", "firecrawl_*"]
  }
}
```
