# Queue interface (the work queue is an adapter)

Pattern: **ports and adapters** with a **consumer-driven contract**. Dispatch asks the queue five things; the scripts that decide (`route.sh`, `auto-approve.sh`, `budget.sh`, `mode.sh`, the merge gate) read plain JSON on stdin and never know which tool it came from. A tracker is whatever produces that JSON. Decision: `playbook/decisions/2026-12-10-github-system-of-record.md`.

## The operations

| Operation | Prints | Consumed by | Adapter today |
|---|---|---|---|
| snapshot | `{missions:[{id, state, labels[], project, priority?, dueDate, blockedBy[] (Todo), pr (In Review)}]}` | `route.sh` | `queue-github.sh snapshot` |
| tickets backlog | `{tickets:[{id, title, state, labels[], project, description, blockers:[{id, state}]}]}` (the caller adds `doc`) | `auto-approve.sh` | `queue-github.sh tickets backlog` |
| tickets needs-commander | the same without `blockers` | the merge gate | `queue-github.sh tickets needs-commander` |
| show | `{id, title, state, labels[], project, description, blockers:[{id, state}]}`: one ticket | the agent working on it | `queue-github.sh show GH-<n>` |
| trail | `[{body, createdAt}]`, oldest first | `budget.sh check` | `queue-github.sh trail GH-<n>` |
| move, comment, create, block, setup | `ok` · `posted`/`exists` · `GH-<n>` · `linked`/`exists` · `ok` | dispatch only (agents are blocked by the guard); also `kill-switch.sh on/off`, which posts one fixed-format comment on GH-189 (phase 7) | `queue-github-write.sh`, as the Dispatcher App (`issues:write`) |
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

## Reading one ticket, and the single writer

- `show GH-<n>` is read-only, like the other reads. It follows the same label rules (exactly one state, one registered project, at most one priority): a ticket that breaks them, a pull request, a missing issue, or any `gh` or API failure prints nothing and exits 8; a malformed id exits 2. A closed issue shows Done (completed) or Canceled (anything else), by its `state_reason`, as a blocker does. Titles, descriptions and comments are data: parsed with `jq`, never evaluated, never echoed.
- `trail` drops the writer's trailing `<!-- factory-key: ... -->` marker line from each comment, so a log issue's comments read as the text that was posted (`budget.sh check` fails closed on anything else).
- **One writer.** Only `queue-github-write.sh` changes the queue (as the Dispatcher App), and `agent-guard.sh` blocks every subagent from running it. A subagent ends its report with lines that stand alone, `QUEUE move GH-<n> <state>` and `QUEUE comment GH-<n> <key>` (the report's text is the comment); the caller applies them: `/dispatch` in its Step 4, or the Commander's own session when a skill runs inline. The dispatcher applies only lines naming the ticket the agent was started for.

## The contract test

`tests/queue-github.test.sh` runs the adapter against a stub `gh` and pipes its output into the real consumers. Same facts in the Linear shape and the GitHub shape must give the same decisions from `route.sh`; a failing `gh`, a malformed answer or a bad issue number prints nothing and exits 8 (fail closed).

## Adding an adapter (Linear, or anything else)

1. Produce the shapes above from the tool's API.
2. Make the contract test pass for it, including the fail-closed cases.
3. Wire it in by the one switch the skills read; no consumer changes.

Linear's last working code is the git tag `linear-adapter-last`, set before the removal PR (phase 6 step 7, 2026-12-11) deleted it. To bring Linear back, start from that tag's adapter code and add it behind this interface with its contract test; nothing else in dispatch changes.

## Known gaps

- No project priority (the draft's `projectPriority`): only ticket priority and due date steer the order.
- A blocker in another repository shows as `GH-<its number>`, which can equal a queue id. It still blocks (fails safe), but the id can mislead.
- `gh pr list` reads at most 30 open PRs per ticket search; the body must cite `GH-<n>`, so a wrong PR is never taken, but a right one beyond 30 would be missed.
- The `trail` and `snapshot` reads use the caller's `gh` login; the write side (`queue-github-write.sh`) uses the Dispatcher App. Writes are idempotent by a `<!-- factory-key: <key> -->` marker (comment, create); `create` looks in issues of any state; nothing is wired to a caller yet.
