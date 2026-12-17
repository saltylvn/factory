# The Factory: decisions, reasons and the options turned down

This page lists every important decision behind The Factory v1.0. For each one it says **what was decided**, **why**, **which other options were considered and turned down**, **what the choice costs**, and **when to look at it again**.

New here? Read [How The Factory works](HOW-IT-WORKS.md) first. This page is the "why" behind it.

## How every decision was judged

Each option was tested against the same four limits. An option wins when it holds under all four, is cheap to undo if it proves wrong, and stays valid when the AI models change.

```mermaid
flowchart LR
  L1["One engineer<br/>my attention is scarce"] --> Q{"Does the option<br/>hold under all four?"}
  L2["A $0 budget<br/>free tiers only"] --> Q
  L3["One laptop<br/>8 cores"] --> Q
  L4["Agents act on their own<br/>and can be wrong or tricked"] --> Q
  Q -->|"yes, and cheap to undo"| WIN["Chosen"]
  Q -->|"no"| OUT["Turned down<br/>(reason written down)"]
```

**The bet behind all of them:** trust the boundaries, not the agents. Models change every few months. Identities, gates, tests and the record of who did what stay valid through every model change, so the work does not go stale.

## All decisions at a glance

| # | Decision | Chosen | Turned down | Pattern name |
|---|---|---|---|---|
| 1 | How agents are organised | One coordinator, many short-lived workers | A swarm; one long-running agent | Orchestrator-worker |
| 2 | Who decides approve and merge | Tested scripts | An AI model; me, by hand, every time | Policy as code |
| 3 | Who reviews | A different, stronger model, at most 3 rounds | Self-review; same model; human-only review | Maker-checker |
| 4 | Who the agents act as | One GitHub identity per role | One shared bot; my own account | Separation of duties |
| 5 | Where rules are enforced | A guard on every action, plus short-lived keys | Rules in prompts only; a container per agent | Least privilege |
| 6 | Who checks the checkers | A job on GitHub's computers | The local scripts' own report | Independent verification |
| 7 | How safety is switched on | Fail closed; all at once, after a proof | One piece at a time; fail open | Fail closed |
| 8 | Automatic merging | Off until identities are proven | On now for low-risk work | Human on the loop |
| 9 | How v1 itself was built | Directly in Claude Code | By the Factory's own builder fleet | (pragmatism) |
| 10 | Where work happens | One private copy of the code per ticket; main only through a pull request | One shared copy; agents push to main | Isolation |
| 11 | What it is made of | Shell scripts with tests | A separate service; a hosted workflow engine | Simplest thing that works |
| 12 | Where the record lives | GitHub only | A separate tracking tool; both behind a switch | Single system of record |
| 13 | Budget | Free tiers only, every limit tracked | Paid runners, paid tracker, paid GitHub features | Constraint as design input |
| 14 | Capacity | Bounded on purpose | As many jobs as get started | Bounded work in progress |
| 15 | Operating modes | Guarded and Express, set per repo | One mode; GitHub's own merge rules | Risk-based change approval |
| 16 | The method | The same six stages for every ticket | Kanban only; Scrum sprints | SDLC |
| 17 | Where ticket state is stored | Labels on the issue | A GitHub Projects status field | (platform limit) |
| 18 | One queue or many | One queue repo with a project label | Tickets in each product repo | Single queue |
| 19 | How v1.0 was released | "Built and locally verified"; proofs moved to v2.0 | Wait for January; pay; test on my laptop | Honest status |
| 20 | Scope after v1.0 | Four lean rules; 34 tickets cancelled | Keep every ticket open | One in, one out |
| 21 | Where the Factory runs | Locally, on one dedicated, always-on Mac | A cloud pipeline; local plus cloud sessions | Local-first |

## The decisions in detail

### 1. One coordinator, many short-lived workers

- **Decided:** one tested script (dispatch) hands out the work. Each worker agent gets one ticket and a fresh start, does it, and stops.
- **Why:** one place decides, so every action traces back to one script. A fresh start per ticket means a bad run cannot spoil the next one.

| Option turned down | What it offered | Why not |
|---|---|---|
| A swarm of agents that talk to each other | Flexible, looks impressive | Hard to limit, test and audit: nobody can say who decided what |
| One long-running agent that does everything | Simplest to start | It drifts as its memory fills up, and it would approve its own work |

- **Cost accepted:** the coordinator is a single point, so it has to stay small and heavily tested.
- **Look again when:** workers run on more than one machine.

### 2. Scripts decide approve and merge, not AI

- **Decided:** approval and merge are decided by scripts that have tests. Agents never decide a merge.
- **Why:** a gate must give the same answer for the same input, and a test must be able to prove it. AI is strong at building and reviewing but is not predictable enough to have the last word.

| Option turned down | What it offered | Why not |
|---|---|---|
| An AI model reviews and decides | Less code to write | Not predictable; text hidden in a file could talk it into a "yes" |
| I approve every step by hand | Maximum control | I become the bottleneck The Factory exists to remove |

- **Cost accepted:** more code to maintain (the gate and its tests) instead of one prompt.
- **Look again when:** never for merge decisions. How deep a review goes can change as the reviewer is measured.

### 3. A different, stronger model reviews, at most 3 rounds

- **Decided:** the Builder runs on a faster model (Sonnet). The reviewer, Sentinel, runs on a stronger one (Opus). A review loop stops after 3 rounds and comes to me.
- **Why:** a reviewer that did not write the code sees what the author missed. Reviewing only reads, so it is the cheaper place to spend the stronger model. The cap turns a stuck loop into a question for me instead of an endless bill.

| Option turned down | What it offered | Why not |
|---|---|---|
| The Builder reviews its own work | Free | An author is blind to their own mistakes |
| The same model reviews | Cheaper | Same blind spots as the author |
| Only I review | Highest judgment | Does not scale; I would read every line of every change |
| Sentinel on the cheaper model too | Lowest cost | Tried for a few hours on 2026-12-09, then reversed: review quality on it was never measured, and the verdict is where quality matters most |

- **Cost accepted:** each review costs more than it would on the cheaper model.
- **Look again when:** measurements show a cheaper reviewer matches the stronger one on risky changes.

### 4. Every agent has its own identity

- **Decided:** each role (builder, reviewer, merger, dispatcher) is its own GitHub App with only the rights its job needs.
- **Why:** "the reviewer approved it" only means something if GitHub can tell the reviewer apart from the builder. Apps are free, their keys expire within an hour, and each carries only its role's rights.

| Option turned down | What it offered | Why not |
|---|---|---|
| One shared bot account | One key to manage | Builder and reviewer would look the same, so an agent could approve its own work |
| Agents act through my own account | No setup at all | Every action would look like mine; nothing could be audited |

- **Cost accepted:** more keys to manage and a one-time setup per role.
- **Look again when:** never. The whole safety layer stands on this.

### 5. Rules are enforced at the tool, not in the instructions

- **Decided:** a guard script runs before every action an agent takes and blocks what that role may not do. Keys are short-lived and limited to one repo and one job.
- **Why:** an instruction like "please do not merge" can be ignored, or overridden by text hidden in a file. A guard that blocks the action cannot be talked out of it.

| Option turned down | What it offered | Why not |
|---|---|---|
| Rules written in the agents' instructions only | Nothing to build | Instructions can be ignored or overridden |
| A container or virtual machine per agent | A stronger wall | Slow to set up and heavy for one laptop on a $0 budget |

- **Cost accepted:** the guard is a list of forbidden things, so new ways around it keep turning up. The limited keys are the real boundary; the guard is the second layer.
- **Look again when:** builds move off the laptop, or a way around the guard causes real damage.

### 6. The checkers are checked on GitHub's computers

- **Decided:** a job on GitHub (the attest job) re-checks who built and who reviewed each change, outside the agents' reach.
- **Why:** the party that benefits from a check must not be the one running it.

| Option turned down | What it offered | Why not |
|---|---|---|
| Trust the local scripts' own report | No test minutes spent | The scripts run on the same machine as the agents, so a tampered script could report anything |

- **Cost accepted:** it spends free test minutes on every pull request.
- **Look again when:** test minutes become the limit.

### 7. Fail closed, and switch safety on all at once

- **Decided:** anything missing or unreadable means "stop and ask me". The identity checks stay off until one full proof run passes, then switch on in a single step.
- **Why:** a half-on safety system gives false confidence, which is worse than none. One switch, proven by a real change going through, makes "on" a fact.

| Option turned down | What it offered | Why not |
|---|---|---|
| Switch each control on as it is finished | Protection arrives sooner, piece by piece | Nobody can say what is actually protected at any moment |
| Fail open (when unsure, keep going) | Work never stops | An unreadable setting would silently remove a safety check |

- **Cost accepted:** the protection arrives later and all at once; some runs are held that did not need to be.
- **Look again when:** never for identity checks.

### 8. Automatic merging stays off until identities are proven

- **Decided:** I merge every change until the proof run passes. After that, only low-risk changes may merge without me.
- **Why:** automatic merging is only as safe as the identities behind it, and those are not proven yet.

| Option turned down | What it offered | Why not |
|---|---|---|
| Auto-merge low-risk changes now | Saves me a step per ticket today | It would rest on identity checks that have not been proven |

- **Cost accepted:** I am the merge bottleneck for now.
- **Look again when:** the proof run passes (planned for January 2027).

### 9. v1 was built directly, not by the Factory's own builder fleet

- **Decided:** I built the safety layer directly in Claude Code, one change at a time, each with a Sentinel review.
- **Why:** the fleet overloaded the laptop (a load of 29 on 8 cores) and its coordination cost more than it saved for this kind of work. It also avoids a system building its own safety controls.

| Option turned down | What it offered | Why not |
|---|---|---|
| Let the fleet build its own safety layer | Proof that the Factory can build itself | Slower in practice, and the thing being guarded would be writing its own guard |

- **Cost accepted:** v1 is not itself proof that The Factory works unattended. The drill and the proof run carry that.
- **Look again when:** now that v1 is done, product work goes back through The Factory.

### 10. One private copy of the code per ticket; main only through a pull request

- **Decided:** every ticket is built in its own copy of the code (a worktree). Nothing reaches the main branch except through a reviewed pull request.
- **Why:** several builds can run at once without touching each other, and every change passes tests, review and the gate.

| Option turned down | What it offered | Why not |
|---|---|---|
| Branches in one shared copy | Less disk space | Two agents would overwrite each other's files |
| Agents push straight to main | Fastest | No tests, no review, no way to stop a bad change |

- **Cost accepted:** disk space, and old copies to clean up.
- **Look again when:** never.

### 11. Shell scripts with tests, not a separate service

- **Decided:** The Factory is shell scripts, each with tests. No server, no build step, no dependencies.
- **Why:** it lives where Claude Code lives: guards, commands and gates are all shell commands. Scripts run the same on the laptop and on GitHub.

| Option turned down | What it offered | Why not |
|---|---|---|
| A service written in TypeScript | A safer language with types | Needs a build step, dependencies and somewhere to run |
| An agent framework or hosted workflow engine | Durable state and fine control | A new service to host and secure, extra AI spending, and a rebuild of what Claude Code already provides |

- **Cost accepted:** shell is easy to get subtly wrong, so it needs more tests than a typed language would.
- **Look again when:** one piece of logic outgrows what a script can say clearly; that piece moves to TypeScript behind the same command.

### 12. GitHub is the only system of record

- **Decided:** tickets, code, tests, reviews and merges all live on GitHub. An earlier tracking tool was removed. The scripts still reach the to-do list through one small interface, so another tool could be added later as one adapter.
- **Why:** everything about a change sits on one timeline, each step under the right agent's identity. The earlier tool hit its free limit and needed a second set of identities.

| Option turned down | What it offered | Why not |
|---|---|---|
| Keep the earlier tracking tool as the to-do list | A faster, nicer planning screen | It hit its free limit and needed its own identities and keys |
| Keep both behind a switch | Flexibility | Two live systems, two records of who did what |
| Remove it and wire GitHub straight into every script | Least work today | A future tool would mean rewriting everything |

- **Cost accepted:** a less polished planning screen, and a migration.
- **Look again when:** other people join and need a richer planning tool.

### 13. Free tiers only, every limit tracked

- **Decided:** the only paid tool is the Claude Code subscription. Every free limit is watched, with a stop before it is reached.
- **Why:** the budget is $0. It also shows the controls can be built without enterprise tools.

| Option turned down | What it offered | Why not |
|---|---|---|
| Paid test runners | No waiting on free minutes | Costs money |
| GitHub's paid merge rules (branch protection on private repos) | The standard way to stop bad merges | Not available on the free plan for private repos, so the same protection was built from identities and scripts |
| A paid tracking tool | No issue limit | Costs money |

- **Cost accepted:** some controls are weaker or slower than the paid versions. The free test minutes ran out on 2026-12-11, which is why the last proofs moved to January.
- **Look again when:** the budget changes.

### 14. Capacity is bounded on purpose

- **Decided:** a fixed number of builders, shared slots for test runs across the whole machine, and daily caps.
- **Why:** on one laptop, unlimited parallel work slows every job at once. Steady beats spiky.

| Option turned down | What it offered | Why not |
|---|---|---|
| Run as many jobs as get started | Maximum speed on paper | In practice everything slowed down together |

- **Cost accepted:** a job sometimes waits for a slot.
- **Look again when:** work runs on more than one machine.

### 15. Two modes: Guarded and Express

- **Decided:** each repo is set to Guarded (I approve and merge everything) or Express (scripts approve and merge low-risk work; risky work still comes to me). Guarded is the default. See [when I am in the loop](HOW-IT-WORKS.md#when-i-am-in-the-loop-and-when-i-am-not).
- **Why:** low-risk work should not wait for me, and risky work must. Which is which is decided by a written list of risky files that a script checks, not by an agent's opinion.

| Option turned down | What it offered | Why not |
|---|---|---|
| One mode only (always ask me) | Simplest | I stay the bottleneck for typo fixes |
| GitHub's own branch protection and auto-merge | The standard answer | Not available for private repos on the free plan, and it cannot check Sentinel's verdict or the risky-file list |
| A free organisation with a read-only bot that opens pull requests from a copy | Real prevention at $0 | It means moving the repo and a live test; kept as a later option |

- **Cost accepted:** two modes to explain and test.
- **Look again when:** the proof run passes and Express is switched on for the first repo.

### 16. The same six stages for every ticket

- **Decided:** every ticket goes through Plan, Approve, Build, Review, Merge, Done. These map to the standard software development life cycle (SDLC), and The Factory uses the standard words for them.
- **Why:** one well-known method makes The Factory explainable to anyone, and every stage has a gate, so quality does not depend on one agent.

| Option turned down | What it offered | Why not |
|---|---|---|
| Kanban only (cards moving across a board, no named phases) | Simpler | Hides where the gates are |
| Scrum sprints | Familiar to teams | Fixed two-week cycles do not fit agents that can run every 20 minutes |
| Military-style words for everything | Fun, matches the agent names | Needed a translation step on every read; only the agent names were kept |

- **Cost accepted:** no shortcut for tiny changes; every ticket passes every stage.
- **Look again when:** not planned.

### 17. Ticket state is stored in labels

- **Decided:** a ticket's state (to do, in progress, in review, done) is one label on the GitHub issue.
- **Why:** on a personal GitHub account, an App cannot read or write a Projects board. A label can be written with an App's key, and every change is recorded with who made it.

| Option turned down | What it offered | Why not |
|---|---|---|
| A status column on a GitHub Projects board | A nicer board view | Apps cannot write to it on a personal account; only a long-lived personal key can, which breaks decision 4 |

- **Cost accepted:** the board is only a view, not the source of truth.
- **Look again when:** GitHub lets Apps use Projects on personal accounts.

### 18. One queue for all projects

- **Decided:** all tickets live in this repo, each with a `project:` label. Pull requests still open in each product's own repo.
- **Why:** one key scope, one list to read, ticket numbers stay unique.

| Option turned down | What it offered | Why not |
|---|---|---|
| Tickets in each product repo | Tickets sit next to their code | Many lists to read, many key scopes, clashing ticket numbers |

- **Cost accepted:** a ticket and its code are in different repos.
- **Look again when:** a product gets its own team.

### 19. v1.0 was released as "built and locally verified"

- **Decided:** v1.0 was released on 2026-12-11 with an honest label. Everything is built and passes the full test suite on my laptop. The three proofs that need GitHub's test machines moved to v2.0 (January 2027).
- **Why:** the free test minutes ran out on the same day. Saying exactly what is proven and what is not is worth more than a later date or a false "done".

| Option turned down | What it offered | Why not |
|---|---|---|
| Wait until January to call v1 done | A cleaner "fully proven" label | Three more weeks of an open milestone, with nothing left to build |
| Pay for more test minutes | Finish this weekend | Breaks decision 13 |
| Run the tests on my own laptop and count that as proof | Free and immediate | The tests would run where the agents live, which breaks decision 6 |
| Call it fully proven anyway | Looks better | Not true |

- **Cost accepted:** v1.0 carries three open proofs, written down in the README and in [runbook R5](playbook/runbooks.md).
- **Look again when:** the free minutes reset (about 2027-01-01).

### 20. Lean rules for 2027

- **Decided:** four standing rules, and 34 of 68 open tickets cancelled.
  1. Before any ticket: does this make a product ticket ship faster or safer? If not, cut it.
  2. No changes to the guard, gate, dispatch or key scripts until the proofs pass.
  3. Declutter before adding features: one in, one out.
  4. Measure from data that real work produces; do not build dashboards ahead of it.
- **Why:** The Factory is a tool for building products, not a product. Every extra part has to be tested, explained and kept working.

| Option turned down | What it offered | Why not |
|---|---|---|
| Keep every ticket open "for later" | Nothing is lost | A long list hides the few tickets that matter |
| Build the dashboards and measurements first | Nice to show | They would measure data that no real product work has produced yet |

- **Cost accepted:** some good ideas were closed. Each has a written reason and can be reopened.
- **Look again when:** after the first product tickets have run through The Factory.

### 21. The Factory runs locally, on purpose

- **Decided:** the Factory is a local-only build system. The agents, the scripts (dispatch, guard, gates, kill switch) and the identity keys run on one dedicated, always-on Mac. GitHub, Anthropic's models and Vercel stay in the cloud as they are.
- **Why:** the keys never leave one machine, the guard sees every action, nothing is rented, and one kill switch stops everything. An always-on Mac removes the main cost of running locally.

| Option turned down | What it offered | Why not |
|---|---|---|
| Move the pipeline to the cloud | Builds run while my own computer is off | The keys and the guard would live in a cloud environment, runners cost money, and there is a second place to secure |
| Local, plus cloud sessions when the Mac is off | Builds any time | A cloud session has no guard and no agent identities, so its work skips the pipeline's controls |

- **Cost accepted:** work stops if the Factory Mac is off or lost (runbook R3 rebuilds it), and one machine caps how many builders run at once.
- **Look again when:** other people need to run builds, or one machine can no longer keep up.

## Decisions that changed

Changing a decision is normal. What matters is that the change is written down with its reason. An accepted record is never edited to say something new; a new record replaces it.

```mermaid
timeline
  title Decisions that were reversed or replaced
  2026-12-07 : Military-style words replaced by standard SDLC words (agent names kept)
  2026-12-09 : Reviewer moved to the cheaper model, then back to the stronger one the same day
             : Builder fleet set aside; v1 built directly
             : A separate tracking tool dropped
  2026-12-10 : GitHub becomes the only system of record
  2026-12-11 : Free test minutes run out; v1.0 released as locally verified; proofs move to v2.0
             : 34 tickets cancelled; four lean rules adopted
```

| What changed | From | To | Why |
|---|---|---|---|
| The reviewer's model | Cheaper model | Stronger model | The verdict is where quality matters most, and quality on the cheaper model was never measured |
| How v1 was built | The Factory's own fleet | Directly, one change at a time | The fleet overloaded the laptop |
| The to-do list | A separate tracking tool | GitHub issues | Free limit reached; a second set of identities |
| The words used | Military-style terms | Standard SDLC terms | No translation step; the standard words are the ones worth learning |
| The v1.0 finish line | All proofs passed | Built and locally verified | Free test minutes ran out |
| Renaming the agents | Planned for December | Not applied; at most one rename, after v2.0 | A rename touches every script and log; not worth the risk before the proofs |

## Where the full records are

| What | Where |
|---|---|
| Decisions 1 to 14 in their original wording, with ticket numbers | [`playbook/build-plan.md`](playbook/build-plan.md), section 5 |
| One file per decision, with context and consequences | [`playbook/decisions/`](playbook/decisions/) |
| The overall architecture decision and its four options | [`playbook/decisions/2026-12-09-factory-v1-architecture.md`](playbook/decisions/2026-12-09-factory-v1-architecture.md) |
| Guarded and Express modes | [`playbook/decisions/2026-12-09-guarded-express-modes.md`](playbook/decisions/2026-12-09-guarded-express-modes.md) |
| Local-only by design | [`playbook/decisions/2026-12-17-local-only-by-design.md`](playbook/decisions/2026-12-17-local-only-by-design.md) |
| Things left out on purpose | [How The Factory works](HOW-IT-WORKS.md#left-out-on-purpose) |
| Lessons learned along the way | [`playbook/lessons.md`](playbook/lessons.md) |

`playbook/decisions/` also holds a few records about the default tools for my product projects (AI models, hosting, analytics). Those are about what The Factory builds, not about The Factory itself, so they are not repeated here.
