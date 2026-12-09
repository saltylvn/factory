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
| Duty | May do it | May never | Enforced by (prevent, then detect) |
| -- | -- | -- | -- |
| Plan: design docs, tickets | Planner, Commander | Breacher, Sentinel, Recon, Overwatch | Allowlist: `save_document` only in `planner.md` (`tests/duties.test.sh`). Identity: Planner's Linear app. |
| Score readiness (maker) | Planner | everyone else | Guard (MCP): a `save_issue` with a `**Readiness:**` line is blocked for every role but Planner. Detect: later description edits by a non-Planner hold the ticket. |
| Check readiness (checker) | `readiness.sh` caps (script), Sentinel's readiness check (Express) | Planner | Script: auto-approve needs maker and checker at 3/3/3 on the same scope hash, from the right actor ids. |
| Approve to build (Backlog to Todo) | Commander (`/approve`, Linear UI); `auto-approve.sh` in Express | Planner, Breacher, Sentinel, Recon | Guard (MCP): `save_issue` to Todo blocked for every agent role. Script: `route.sh` builds a Todo ticket only with approval evidence. |
| Build: commit, push, open PR | Breacher | all others | Allowlist: Write/Edit only in `breacher.md` (`tests/duties.test.sh`). Identity: Breacher App key. Guard: worktree-only writes. |
| Review: the verdict | Sentinel | Breacher (and everyone) | GitHub native: the PR author cannot approve its own PR. Identity: Sentinel's own App. Script: the merge gate counts only Sentinel's reviews. |
| Review slices | Sentinel Teams (report only to Sentinel) | any Linear write | Allowlist: `sentinel-team.md` holds no `save_*` tool (`tests/duties.test.sh`). |
| Score merge confidence | Sentinel proposes; `confidence.sh` caps from facts | Breacher | Script caps; verifier re-reads the review on GitHub. |
| Merge | `merge-gate.sh` (Express); Commander otherwise | every agent | Identity: Merger App key minted only for `merge-gate.sh`. Guard: no `gh pr merge`. Detect: attest job on main. |
| Change runtime settings (Factory settings doc) | Commander | all agents | Scope: only Planner keeps Linear document write. Guard (MCP): Planner blocked on the settings doc id. |
| Change safety controls (guard, gates, `ops/*`, `agents/*.md`, `.github/*`) | Commander, by merging a PR | auto-merge never; agents never on disk | Script: risky paths never auto-merge. Guard: on-disk writes to `ops/*` blocked. |
| Kill switch | Commander; scripts may pause | agents turning it off | Guard: no role removes `.kill-switch`, `.stand-down` or writes `logs/`. |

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
