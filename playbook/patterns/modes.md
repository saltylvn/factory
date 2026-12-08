# Modes: Guarded and Express

How dispatch knows the Factory's mode and each repo's setting on every run. Design doc: "Guarded / Express modes, prototype lane and War Room setup" (Factory project). Anything unreadable means **Guarded** (fail closed).

## Where the settings live
One Linear document, **"Factory settings"**, in the **Factory** project. Dispatch fetches it with the Linear MCP `get_document` and pipes the markdown into `skills/dispatch/scripts/settings.sh`. The Commander edits it in Linear (later from the War Room Setup panel).

The doc holds prose plus exactly **one** fenced `json` block:

```json
{
  "version": 1,
  "mode": "guarded",
  "repos": {
    "saltylvn/factory": "guarded",
    "saltylvn/war-room": "guarded"
  },
  "updatedAt": "2026-12-08T00:00:00Z"
}
```

| Field | Values |
|---|---|
| `version` | `1` |
| `mode` | `guarded` or `express` (the Factory-wide mode) |
| `repos` | object of `"<owner>/<repo>": "guarded" \| "express" \| "prototype" \| "off"` |
| `updatedAt` | ISO 8601 date-time of the last edit |

A repo that isn't listed means `guarded`.

## settings.sh
```bash
bash ~/Builder/skills/dispatch/scripts/settings.sh <file>   # or pipe the doc markdown on stdin
```
Prints `MODE=<mode>`, then one `REPO <owner/repo> <setting>` line per listed repo (sorted). Always exits 0.

**Fail closed:** no json block, more than one, an unclosed block, bad JSON, `version` not 1, an unknown enum, a repo name that isn't `owner/repo`, or a missing/non-ISO `updatedAt` → `MODE=guarded`, `REPOS=none`, one-line reason on stderr. Dispatch keeps running in Guarded.

## Locked rules (enforced in settings.sh, not only in the doc)
- **Factory first:** while `FACTORY_FIRST=1` (default; any value other than `0` counts as on), a product repo set to `express` or `prototype` is read as `off`. Product repo = not the factory, not war-room, and not a registry row (`ops/projects.tsv`) whose local path is under `projects/_sandbox/`. `guarded` and `off` are unchanged.
- **The factory repo is never `prototype`:** it is read as `guarded`.

Each override prints a one-line note on stderr. Changing a locked rule is a Commander decision.

## What dispatch does with it (OPS-85)
- **Every run:** `mode.sh` (doc on stdin) logs `MODE=<mode>` to `logs/dispatch.log` and saves the repo settings to `logs/dispatch-settings`. `caps.sh` reads today's latest MODE line; none → Guarded.
- **Guarded:** today's behavior (6 Breacher/day, 2 per run, or the sprint caps). Only the Commander moves tickets to Todo (`/approve`).
- **Express:** at least 10 Breacher/day and 3 per run. A run under 18 minutes after the last one is skipped (20-minute cadence, 2-minute jitter tolerance) (`logs/dispatch-last-run`). `auto-approve.sh` moves a Backlog ticket to Todo only if it is agent-ok, not human, every blocker is Done, and its repo is express or prototype; the comment is `[Overwatch] Auto-approved (Express)`.
- **Off (any mode):** `route.sh` gives a repo set to `off` no actions at all. With Factory-first on, a product repo set to `express` or `prototype` reads as `off`, so it gets no dispatch actions either. Every snapshot mission must carry `project` (route.sh exits 2 without it).
- The kill switch and the daily caps hold in both modes. The schedule itself (hourly vs every 20 minutes) is a Commander step on the scheduled task.

## Seed document
The seed "Factory settings" doc holds the block above (mode guarded; factory and war-room guarded). Linear: [Factory settings](https://linear.app/saltylvn/document/factory-settings-98355a6462a6) (Factory project → Documents).

## Steering the order (OPS-105)
Dispatch works the board in a fixed order, computed by `route.sh` (never agent judgment), before the per-run caps cut the rest:
1. Repos set to `off` get nothing.
2. **Project priority** in Linear: Urgent, High, Medium, Low, then No priority.
3. **Ticket due date**: nearest first; no due date last.
4. **Ticket priority**: Urgent → No priority.
5. Ties: in-flight work first (escalate, research, review, fix, build), then the oldest ticket.

To steer the team, set the project's priority and the tickets' due dates (and priority) in Linear; Linear is the one place to set them. Each logged action carries its key (`:ord=p2.d20261210.t1`, `-` = not set) in `logs/dispatch.log`, so the order can be audited.
