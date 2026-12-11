# Queue interface (the work queue is an adapter)

Pattern: **ports and adapters** with a **consumer-driven contract**. Dispatch asks the queue five things; the scripts that decide (`route.sh`, `auto-approve.sh`, `budget.sh`, `mode.sh`, the merge gate) read plain JSON on stdin and never know which tool it came from. A tracker is whatever produces that JSON. Decision: `playbook/decisions/2026-12-10-github-system-of-record.md`.

## The operations

| Operation | Prints | Consumed by | Adapter today |
|---|---|---|---|
| snapshot | `{missions:[{id, state, labels[], project, priority?, dueDate, blockedBy[] (Todo), pr (In Review)}]}` | `route.sh` | `queue-github.sh snapshot` |
| tickets backlog | `{tickets:[{id, state, labels[], project, description, blockers:[{id, state}]}]}` (the caller adds `doc`) | `auto-approve.sh` | `queue-github.sh tickets backlog` |
| tickets needs-commander | the same without `blockers` | the merge gate | `queue-github.sh tickets needs-commander` |
| trail | `[{body, createdAt}]`, oldest first | `budget.sh check` | `queue-github.sh trail GH-<n>` |
| move, comment, create, block, setup | `ok` · `posted`/`exists` · `GH-<n>` · `linked`/`exists` · `ok` | dispatch only (agents are blocked by the guard) | `queue-github-write.sh`, as the Dispatcher App (`issues:write`) |
| settings | the settings markdown | `mode.sh` | arrives with the settings file in the repo |

Field rules are the consumers' own (header of `skills/dispatch/scripts/route.sh`). State names are the Factory's vocabulary: Backlog, Todo, In Progress, In Review, Needs Commander, Done, Canceled.

## GitHub data model

- A ticket is an **open issue in `saltylvn/the-factory`**. Its id is `GH-<issue number>`.
- **State:** exactly one label `state:backlog|todo|in-progress|in-review|needs-commander`. Done is a closed issue (completed); Canceled is a closed issue (not planned).
- **Project:** exactly one `project:<name>` label naming a row of `ops/projects.tsv`.
- **Priority:** optional `priority:urgent|high|medium|low`. **Due date:** the milestone's. **Blockers:** the issue's "blocked by" dependencies; only open ones block.
- Other labels (`agent-ok`, `human`, `needs-research`, `customer-facing`, types) pass through unchanged.
- **PR link:** the PR body cites `GH-<n>`; the adapter takes the open PR whose body cites it.
- A ticket that breaks a rule (two state labels, no project, an unknown project) is **skipped with a note on stderr** (its number only) and never acted on: fail closed.
- Why labels and not a Projects board: GitHub Apps cannot write user-owned Projects, and a personal account is what the Factory runs on.

## The contract test

`tests/queue-github.test.sh` runs the adapter against a stub `gh` and pipes its output into the real consumers. Same facts in the Linear shape and the GitHub shape must give the same decisions from `route.sh`; a failing `gh`, a malformed answer or a bad issue number prints nothing and exits 8 (fail closed).

## Adding an adapter (Linear, or anything else)

1. Produce the shapes above from the tool's API.
2. Make the contract test pass for it, including the fail-closed cases.
3. Wire it in by the one switch the skills read; no consumer changes.

Linear's last working code is tagged `linear-adapter-last` before it is removed.

## Known gaps

- No project priority (the draft's `projectPriority`): only ticket priority and due date steer the order.
- A blocker in another repository shows as `GH-<its number>`, which can equal a queue id. It still blocks (fails safe), but the id can mislead.
- `gh pr list` reads at most 30 open PRs per ticket search; the body must cite `GH-<n>`, so a wrong PR is never taken, but a right one beyond 30 would be missed.
- The `trail` and `snapshot` reads use the caller's `gh` login; the write side (`queue-github-write.sh`) uses the Dispatcher App. Writes are idempotent by a `<!-- factory-key: <key> -->` marker (comment, create); `create` looks in issues of any state; nothing is wired to a caller yet.
