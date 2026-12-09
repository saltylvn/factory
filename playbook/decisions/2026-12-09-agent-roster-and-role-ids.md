# Agent roster, lifecycle, role ids and legacy-name aliases
Date: 2026-12-09 · Status: accepted (Commander; OPS-195) · Design doc: "Apply the December agent roster" (3.1, 3.2, 3.6)

This record is documentation only. No agent file, guard, label or name in use changes here. It is the translation key for every later roster ticket and for tickets written before the rename (their text keeps the old names; nobody rewrites them).

## Lifecycle
Plan, Approve, Build, Review, Merge, Complete

Approve is the Commander. Merge is a script stage (the merge gate), not an agent.

## Role ids
Role ids are the machine key: guard rules, identities, logs and War Room join on the role id, never on a display name (surrogate key). Display names are for people.

Role ids: `plan` `research` `commander` `build` `build-team` `review` `review-team` `merge` `report` `complete` `dispatch`

| Role id | Stage | Display (decided) | Legacy (today) |
| -- | -- | -- | -- |
| `plan` | Plan | Command Post Agent | Planner |
| `research` | Plan (sub) | Recon Agent | Recon |
| `commander` | Approve | Commander | Commander |
| `build` | Build | Assault Agent | Breacher |
| `build-team` | Build (sub) | Strike Team Alpha/Bravo | Breacher's Team Alpha/Bravo |
| `review` | Review | Overwatch Agent | Sentinel |
| `review-team` | Review (sub) | Overwatch Team Alpha/Bravo (proposed; design doc open question 3) | Sentinel Team Alpha/Bravo |
| `merge` | Merge | Merge gate (script plus Merger identity, no agent) | `merge-gate.sh` |
| `report` | Complete | Debrief Agent (read-only) | Overwatch (`/status-report`) |
| `complete` | Complete | Debrief Agent (closes tickets, STATUS.md) | new |
| `dispatch` | all | script-driven dispatcher (proposed; design doc open question 4) | Overwatch (`/dispatch`) |

`report` and `complete` share a display name but stay two role ids: the read-only reporter must not gain the right to close tickets because the page gives them one name.

## Alias table
A signature (`[Name]` comment prefix) or Linear label token maps to a role id. Readers accept legacy tokens forever (logs are append-only); only the emitters change at cutover.

| Token | Role id | Rule |
| -- | -- | -- |
| `Planner` | `plan` | still maps to `plan` after the rename; display becomes Command Post |
| `Breacher` | `build` | still maps to `build` after the rename; display becomes Assault |
| `Sentinel` | `review` | accepted forever for history |
| `Overwatch` | before the cutover timestamp: `report` or `dispatch`; at or after the cutover timestamp: `review` | the cutover timestamp is one registry value |
| `Debrief` | `report` or `complete` | new emitter token |
| `Recon` | `research` | unchanged |

Until the cutover (a Commander-merged PR, after the identity work), `[Overwatch]` still means reporter or dispatcher, and `[Sentinel]` is the reviewer.

## Merge approval
Guarded mode, risky paths and anything the merge gate holds are merged by the Commander; in Express the merge gate merges only the easy ones, after the reviewer's verdict, the calibration gate and the preflight. Express is not on until identities, guard, evals and the drill have landed.

## Sub-agent mapping
The Notion "Agentic File Workshops" page lists five sub agents. They are not added as parallel agents; they map onto the roster so nothing is built twice (Commander decision, OPS-195 comment).

| Workshop sub agent | Roster role |
| -- | -- |
| `code-reviewer` | `review` |
| `security-checker` | `review` (and `review-team` Alpha, security) |
| `test-writer` | `build-team` |
| `codebase-searcher` | `research` (Recon, Haiku) |
| `docs-status-updater` | `report` / `complete` (Debrief, Haiku, deterministic STATUS.md per OPS-200) |

`review-team` Bravo covers acceptance criteria and tests.
