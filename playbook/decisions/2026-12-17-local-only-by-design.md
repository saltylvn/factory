# Decision record: The Factory is a local-only build system, by design

## Date
2026-12-17 · Ticket: none (Commander's decision, before the first product build)

## Status
accepted (Commander, 2026-12-17)

## Context
Before the first product build through The Factory, the question came up: does a build need my computer on, or is the design something Claude uses from the cloud? The answer is that the build agents run on my computer. The design docs and playbook are files that Claude reads, but the agents that act on them are Claude Code sessions on my machine:

- Skills are linked into `~/.claude/skills` by `scripts/bootstrap.sh`.
- Every agent tool call passes the guard hook (`scripts/agent-guard.sh`) in the local Claude Code.
- Breacher builds in worktrees under `~/Builder/_worktrees`; project code is cloned into `~/Builder/projects/`.
- The GitHub App keys behind each agent identity (builder, sentinel, merger, dispatch) live only in `~/.config/factory/` and never leave the machine.
- Dispatch, the gates and the kill switch are local scripts; scheduled runs are Claude Code scheduled tasks on that machine.

`HOW-IT-WORKS.md` listed a cloud runner as "the upgrade path". This record says that is not the plan.

## Options considered
1. **Local-only: the Factory runs on one dedicated, always-on Mac (a Mac Mini).** Trade-off: work stops if that machine is off or lost; one machine caps how many builders run at once.
2. **Move the pipeline to the cloud (cloud Claude sessions or GitHub Actions runners).** Trade-off: the agent keys and the guard would have to live in a cloud environment, paid runners or minutes would break the $0 budget, and the setup gets a second place to secure and debug.
3. **Hybrid: local by default, cloud sessions for builds while the Mac is off.** Trade-off: a cloud session has no guard hook and no agent identities, so its work would skip the pipeline's controls; two ways to build means two sets of rules.

## Decision
Option 1. The Factory is built to run locally, on purpose. A dedicated, always-on Mac runs the agents, the scripts and the scheduled dispatch. GitHub (queue, PRs, CI, the Attest check), Anthropic (the models) and Vercel (the War Room and products) stay in the cloud as they are. There is no plan to move the pipeline to the cloud.

## Why
- **Security:** the identity keys never leave one machine, and the guard sees every action before it happens.
- **$0:** no runners or servers to rent; the Claude Code subscription is the only paid tool.
- **Control:** one kill switch on one machine stops everything.
- **Simplicity:** one environment to set up, secure and debug; everything is a file I can open.
- A dedicated, always-on Mac removes the main cost of local ("my computer must be on") without moving anything to the cloud.

## Consequences
- Builds need the Factory Mac on, awake and online. Keep it plugged in, with sleep off.
- A build started in a cloud Claude session is not a Factory build: it has no guard and no agent identities. Use it only for work outside the pipeline.
- Losing the Mac stops work until runbook R3 (`playbook/runbooks.md`) rebuilds it; everything important is already on GitHub.
- Capacity stays bounded by one machine (4 to 5 builders, shared check slots).

## Revisit when
Other people need to run builds, or one machine can no longer keep up with the product work.
