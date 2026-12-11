# Decision record: GitHub is the Factory's only system of record; Linear is removed behind a queue interface

## Date
2026-12-10 · Plan: phase 6 of `playbook/build-plan.md` (D12, Appendix A)

## Status
accepted (Commander, 2026-12-10). Builds on D12 (2026-12-09), which dropped Linear; this record turns the draft design in Appendix A into the approved one and lists where the build differs from the draft.

## Context
Linear was the work queue, the audit mirror (three log issues), the settings store (the "Factory settings" doc) and a second identity system (one app per role). It reached its free issue limit, and the goal is one place where the ticket, the PR, CI, the Sentinel review and the merge sit on one timeline, each under its own App identity. The Commander wants Linear removed completely, with a way to connect it again later.

Done on 2026-12-10 by the Commander, outside the repo: the War Room's `LINEAR_*` variables were removed from its Vercel project and it was redeployed; the Linear connector was disconnected in Claude.

## Options considered
1. **Keep Linear behind a swappable tracker port.** Trade-off: two systems stay live, so the second identity system and the second audit trail stay.
2. **Remove Linear and hard-wire GitHub into every skill.** Trade-off: simplest today, but a future tool would be a rewrite across skills, agents and scripts.
3. **Remove Linear; reach the queue through one small interface whose only adapter is GitHub.** Trade-off: a few scripts and a contract test to maintain; a later tracker is one adapter.

## Decision
Option 3. The dispatch scripts keep reading the JSON shapes they read from Linear (`playbook/patterns/queue-interface.md`); `skills/dispatch/scripts/queue-github.sh` produces them from GitHub Issues. Linear stays live until a ticket has run plan to merge on GitHub; then its code is removed, after tagging the last commit that has it (`linear-adapter-last`) so it can come back.

## Where this differs from the draft in Appendix A (and why)
1. **State lives in labels, not a Projects Status field.** `saltylvn` is a personal account, and GitHub Apps cannot read or write user-owned Projects (v2); GitHub's own community threads (#46681, #192922) say only a classic personal token can. A label is written with an App token and each change is an attributed event on the issue. A Projects board can still list the issues, but it is a view, not the source of truth.
2. **One queue repo, `saltylvn/the-factory`,** with a `project:<name>` label per ticket, instead of tickets in each product repo. One token scope, one list, ids stay unique. PRs still open in each product repo.
3. **Ids are `GH-<issue number>`.** The shape matches the id checks in 10 scripts (`^[A-Z]+-[0-9]+$`; `git grep -F '[A-Z]+-[0-9]+'` outside `tests/` and `playbook/`), so none of them changes. Old `OPS-` and `SLTY-` ids remain in history and in a marker in each migrated issue.
4. **The migration reads a Linear CSV export, not the API.** The connector is disconnected. The CSV has no comments, but its "Blocked by" column is read: the migration tools link blockers between open tickets on GitHub, and every other Linear blocker is listed in the issue footer.
5. **Project priority is not carried over** (GitHub has no equivalent). Ticket priority (`priority:*` labels) and due date (the milestone's) are. It can come back as a column in `ops/projects.tsv`.

## Why
The simplest design that meets the need: one system, one identity model, one timeline. The interface is the only added piece, and the dispatch scripts already consume plain JSON, so it costs a read-only adapter and a contract test, not a rewrite. Labels are the only state store an App token can write on a personal account.

## Consequences
- `/dispatch` and the skills read Linear until the switch (step 5); with the connector disconnected they cannot run until then. Builds run directly in Claude Code meanwhile, so nothing in flight depends on them.
- The War Room's Linear panels show an auth error until it is rebuilt on GitHub data (phase 7).
- Settings move to a file in the repo, changed only by a PR the Commander merges; the settings-doc audit is retired.
- The audit mirrors (dispatch, eval, decision logs) become GitHub issues written by a Dispatcher App, which the Commander creates.
- The migration, the switch and the removal are separate PRs; removal comes only after one ticket has run end to end on GitHub.

## Revisit when
Other people join and need a richer planning tool, or GitHub lets Apps use user-owned Projects.
