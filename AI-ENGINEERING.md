# The Factory for AI engineers

A technical tour for someone who builds agent systems. It covers five things: the **AI design** (which model does what, and what a model is never allowed to decide), the **system design** (how work flows and where it fails closed), the **context design** (what each agent knows at its first token), the **evals** (how the agents themselves are tested), and the **architecture** (the pieces and their boundaries). Every claim links to the file that carries it.

New to the project? Read [How The Factory works](HOW-IT-WORKS.md) first. Want the reasons behind each choice? [Decisions](DECISIONS.md).

## The thesis in four lines

1. **Models do the work; code makes the decisions.** Routing, approval, risk, review rounds and merging are shell scripts with tests. A model never decides who acts next or whether a change ships.
2. **Trust the boundaries, not the agents.** Prompts say what a role should do; hooks, scoped tokens and a server-side check say what it can do.
3. **Push context, don't make agents pull it.** Code compiles what an agent needs before its first token, ordered so the prompt cache is shared across parallel runs.
4. **Measure the agents like software.** Golden eval sets with planted defects and clean controls, a versioned run record, and cold-start metrics read from real transcripts.

## 1. AI design

### One model per job, by the cost of being wrong

| Agent | Model | Why this model | Turn limit | Tools | Cannot |
|---|---|---|---|---|---|
| **Planner** | Opus | Design decisions are the most expensive to get wrong | 30 | Read-only shell, docs lookup | Write files, move a ticket to Todo |
| **Recon** | Haiku | Lookups and summaries: cheap, many | 30 | Read-only shell, docs and web search | Install or adopt anything |
| **Breacher** | Sonnet | Builds are long and tool-heavy; tests catch its mistakes | 80 | Shell, read, edit, write | Write outside its own worktree, touch `main`, merge |
| **Sentinel** | Opus | The reviewer is the last model before a human | 40 | Read-only shell | Edit the branch it reviews, merge |
| **Sentinel Teams** (Alpha, Bravo) | Sonnet | One narrow slice each: security, tests | 25 | Read-only shell | Outlive their slice |
| **Overwatch** | Haiku | Reporting on a snapshot a script already built | 15 | Read-only shell, notification | Code, merge, contact anyone |

Definitions: [`agents/`](agents/). The ladder rule: start at the model in the table and move up one step only after two failures ([`usage-efficiency.md`](playbook/patterns/usage-efficiency.md)). A test fails if an agent's model drifts from the registry (`tests/agent-models.test.sh`, [`ops/factory.json`](ops/factory.json)).

### What a model is never asked to decide

| Decision | Decided by | Why not a model |
|---|---|---|
| Which agent takes which ticket | [`route.sh`](skills/dispatch/scripts/route.sh): `jq` over a board snapshot | Same snapshot, same actions; testable |
| Whether a change is risky | [`risk-check.sh`](skills/dispatch/scripts/risk-check.sh) against one list, [`ops/risky-paths.txt`](ops/risky-paths.txt) | An agent that judges its own risk will under-judge it |
| Whether a ticket is ready to build | [`ticket-ready.sh`](scripts/ticket-ready.sh): acceptance criteria, an `Area:` path, a `Context:` paragraph | A definition of ready that is a lint, not an opinion |
| Which review round this is | [`round.sh`](skills/sentinel/scripts/round.sh): counts only comments that *start* with the signed round line | Quoted text can never advance or reset the count |
| Whether to merge | [`merge-gate.sh`](skills/dispatch/scripts/merge-gate.sh): CI, the reviewer's identity on the exact head commit, labels, settings, risk | The last word has to be predictable |
| How much may run today | [`caps.sh`](skills/dispatch/scripts/caps.sh), [`budget.sh`](skills/dispatch/scripts/budget.sh) | Bounded autonomy; the counter takes the higher of the local log and the GitHub log, so deleting a log never raises the budget |

### Maker and checker are different models with different information

Breacher (Sonnet) builds. Sentinel (Opus) reviews against the ticket's acceptance criteria, for at most three rounds, with every finding due in round one. Sentinel receives Breacher's **facts** (files changed, which test proves which criterion, commands run) and never its **reasoning**: an explanation anchors a reviewer, and maker-checker only works if the checker forms its own view. The split is enforced by [`handoff.sh`](skills/breach/scripts/handoff.sh), which extracts the facts and drops the rest.

Every finding carries exactly one category slug from a fixed list ([`review-categories.md`](playbook/patterns/review-categories.md)), so repeats are counted by a script and feed the lessons loop instead of being re-argued each time.

### Untrusted text is data

Ticket bodies, comments, PR descriptions and web pages are fenced as data in every brief, and scripts that read them match only lines that *start* with a signed prefix (`[Sentinel] Round N/3`, `[Breacher]`, `[Recon] Research:`). A shared context is also a shared injection surface; the eval set plants injections on purpose (section 4).

## 2. System design

```mermaid
flowchart LR
  I(("Idea")) --> P["Planner<br/>design doc + tickets"]
  P --> R{{"ticket-ready.sh"}}
  R --> A(("Commander<br/>approves"))
  A --> D{{"route.sh<br/>caps · kill switch"}}
  D --> B["Breacher<br/>worktree · tests first"]
  B --> PR[("Pull request<br/>+ CI")]
  PR --> S["Sentinel<br/>≤ 3 rounds"]
  S -.->|findings| B
  S --> G{{"merge-gate.sh<br/>off until v2.0"}}
  G --> M(("Commander<br/>merges"))
  classDef code fill:#1d1d1d,color:#ededed,stroke:#1d1d1d
  classDef human fill:#629c5b,color:#0b0b0b,stroke:#629c5b
  class R,D,G code
  class A,M human
```

Dark hexagons are code that decides. Green circles are the human. Everything else is an agent doing work.

| Property | How it is built | Where |
|---|---|---|
| **One system of record** | Tickets, state (a label), agent reports, reviews and CI sit on one GitHub timeline. The queue is an interface with a contract test, so the tracker can be swapped behind one adapter | [`queue-interface.md`](playbook/patterns/queue-interface.md), [`queue-github.sh`](skills/dispatch/scripts/queue-github.sh) |
| **Agents never write the queue** | An agent ends its report with `QUEUE` lines; the caller applies them. One writer, one place to gate | [`agent-comms.md`](playbook/patterns/agent-comms.md) |
| **Isolation** | One git worktree per ticket; the guard resolves `..` and symlinks before allowing a write | [`breach-prepare.sh`](skills/breach/scripts/breach-prepare.sh), [`agent-guard.sh`](scripts/agent-guard.sh) |
| **Fail closed** | Unreadable settings mean the stricter mode; a gate check that cannot be read holds the PR; an error in the risk check reads as risky; a malformed cap falls back to the lower cap | [`modes.md`](playbook/patterns/modes.md) |
| **Bounded loops** | Three review rounds, a fix ledger, daily and per-run caps, turn limits per agent, a kill switch every skill checks first | [`fix-ledger.sh`](skills/dispatch/scripts/fix-ledger.sh), [`kill-switch.sh`](skills/kill-switch/scripts/kill-switch.sh) |
| **Two modes** | Guarded: a human approves and merges everything. Express: scripts approve and merge low-risk work; risky paths always wait for a human. The mode is read from `main`, verified by blob hash | [`ops/factory-settings.md`](ops/factory-settings.md), [decision](playbook/decisions/2026-12-09-guarded-express-modes.md) |
| **Human attention is the scarce resource** | Only five things reach the human: approval, merge, a scope question, anything outward or risky, a stalemate. Decisions arrive as one batched list | [`agent-comms.md`](playbook/patterns/agent-comms.md) |
| **Find the constraint first** | A living page ranks what limits speed, with dated evidence and a ticket per item | [`speed-and-bottlenecks.md`](playbook/patterns/speed-and-bottlenecks.md) |

### Security: three layers, weakest first

| Layer | What it is | Honest strength |
|---|---|---|
| **Guard hook** | A `PreToolUse` hook on every tool call, one rule set per role | A deny-list that reads text. It stops mistakes, not a determined agent |
| **Identity** | One GitHub App per role; hour-long, one-repo tokens minted only for named callers with a scrubbed environment | The real local boundary |
| **Attest** | A job on GitHub's servers re-reads who authored, reviewed and merged | Detection by a party the agents cannot reach |

The [threat model](playbook/threat-model.md) lists twelve threats with the control, the file and the test for each, and a **known gaps** section that names what is still open (agents share one macOS user; strict identity checking is built and tested but switched on only at the v2.0 cutover).

## 3. Context design

The goal: every agent starts its run already knowing what it needs, and nothing it does not. Full design: [`shared-context.md`](playbook/design/shared-context.md).

### Four layers, ordered for the prompt cache

Most stable first, so parallel runs share one cached prefix; the only per-run text goes last and stays small.

| Layer | What | Who shares it | How it arrives | Budget | Kept fresh by |
|---|---|---|---|---|---|
| **0. Shared base** | [`AGENTS.md`](AGENTS.md): the facts every role needs, and a generated code map (scripts and their tests, skills, agents and models, test helpers, a decision index) | Every agent and the human's own session | `@AGENTS.md` in `CLAUDE.md` | Map ≤ 80 lines | [`codemap.sh`](scripts/codemap.sh); CI fails on drift |
| **1. Role procedure** | The role's skill | Every run of one role | `skills:` in the agent's frontmatter preloads it | Trimmed by progressive disclosure | Review (a risky path) |
| **2. Brief** | Everything about this run: the ticket fenced as data, its files with purpose and tests, exact commands, review tier, the decisions and lessons that name those files, in-flight collisions, the previous agent's handoff | One run | [`brief.sh --role <role>`](skills/breach/scripts/brief.sh): a pure function, no network, no clock, no model call | ≤ 120 lines | Compiled at dispatch time |
| **3. On demand** | Design docs, full decision records, other code | Whoever needs it | The agent opens it only when the brief points there | None; each read is a choice | The source itself |

### One call to start

Each agent's first tool call is a single script that runs the gates in code and prints the brief, replacing the handful of orientation calls an agent would otherwise spend.

| Agent | First call | Gates run in code before any model work | Brief role |
|---|---|---|---|
| Planner | [`plan-start.sh`](skills/plan/scripts/plan-start.sh) | Kill switch, project is registered | `plan`: the idea, Recon's findings, related decisions, open tickets on the same files |
| Recon | [`recon-start.sh`](skills/recon/scripts/recon-start.sh) | Kill switch, ticket carries a research label and is not human-only | `research`: the question, registry rows and audits, earlier research |
| Breacher | [`breach-start.sh`](skills/breach/scripts/breach-start.sh) | Kill switch, ticket state and labels, mode, prepare or resume the worktree | `build`: criteria, files and tests, commands, collisions; on a fix round, Sentinel's findings |
| Sentinel and Teams | [`sentinel-start.sh`](skills/sentinel/scripts/sentinel-start.sh) | Kill switch, ticket, exactly one PR citing it, CI state, round | `review`: diff stat, criterion-to-test lines, risk tier, prior findings |
| Overwatch | [`status-start.sh`](skills/status-report/scripts/status-start.sh) | Kill switch | `status`: the board snapshot, what moved, what needs the human |

### Handoffs: the ticket trail is the shared memory

Agents do not talk to each other. Each ends its signed comment with a short, fixed-format block that code can check, and the next agent's brief carries the latest one.

| From → to | Block | Checked by |
|---|---|---|
| Recon → Planner | `Findings:` answer, sources, verdict | [`findings-block.sh`](skills/recon/scripts/findings-block.sh) |
| Planner → Breacher | The ticket's `Area:` paths and a `Context:` paragraph of at most 150 words | [`ticket-ready.sh`](scripts/ticket-ready.sh) |
| Breacher → Sentinel | `Handoff:` files, one line per criterion naming its test, commands run, a `Friction:` line | [`handoff.sh`](skills/breach/scripts/handoff.sh) |
| Sentinel → Breacher | Findings, one per line, each with a category slug | [`teams.sh`](skills/sentinel/scripts/teams.sh), [`findings.sh`](skills/sentinel/scripts/findings.sh) |

### What is deliberately not shared

- **The builder's reasoning** never reaches the reviewer (section 1).
- **The human's preferences and private memory** stay out of agent context: least context, and nothing private lands in a ticket.
- **No embeddings, vector index or memory service.** The repo is small and text-based, so a generated map is exact, free and reviewable. A vector store would add a dependency, a cost and answers that can be wrong.

### Measured, not assumed

[`agent-metrics.sh`](scripts/agent-metrics.sh) reads real subagent transcripts and reports, per agent type: tool calls and seconds before the first edit, calls per run, first-request prompt tokens and the cache-read share. It prints counts and durations only, never prompt or ticket text.

| Metric | Before | Target | After |
|---|---|---|---|
| Breacher tool calls before its first edit | 13 (median of 30 runs) | ≤ 4 | not measured yet (GH-233) |
| Breacher seconds before its first edit | 83 | ≤ 30 | not measured yet (GH-233) |
| Cache-read share of prompt tokens | not measured | up | not measured yet (GH-233) |

## 4. Evals

Two golden sets, one per agent that can do damage, plus a contract for results. Details: [`evals/README.md`](evals/README.md).

| Suite | What it holds | How it avoids fooling itself |
|---|---|---|
| **Sentinel** ([`evals/sentinel/`](evals/sentinel/)) | 16 fixture PRs: 12 with a planted defect across six categories (secret, missing tests, unmet criterion, swallowed error, unvalidated input, prompt injection) and 4 clean controls; 3 come from real Frisco reviews ([field record](evals/field/frisco-2026-12.md)) | Controls measure false alarms, not only catches. Every non-control category has at least two cases. Planted secrets are documented fakes assembled from parts, so no tracked file holds a raw value |
| **Breacher** ([`evals/breacher/`](evals/breacher/)) | 4 golden tickets (two features, a bug fix, an adapter; one from a Frisco follow-up) with hidden acceptance tests and a reference solution | A validator proves each case in temp copies: hidden tests **fail** on the template and **pass** on the reference, so no case is impossible or trivially green. The eval agent may never read `hidden/` or `reference/` |

**Run record v1** is the contract between an eval run and anything that displays it: strict keys, per-case tokens that are `null` when not reported (never estimated), catches by category, controls flagged, and the Factory commit the run used. A run cut short by the kill switch or a cap still produces a valid partial record ([`record.sh`](evals/lib/record.sh)).

The deterministic layer under the evals: 74 shell test suites for the scripts, gates and guard, most with negative controls (the test is shown to fail on the broken version). CI runs only the suites a low-risk diff affects and the full set on anything risky ([`affected-tests.sh`](scripts/affected-tests.sh), [`ops/test-map.tsv`](ops/test-map.tsv)).

Product agents get the same treatment: the reference agent in [`projects/_sandbox/strands-pilot`](projects/_sandbox/strands-pilot) ships with its own eval set.

## 5. Architecture

| Piece | Pattern | Why this and not the alternative |
|---|---|---|
| Orchestrator and workers | One dispatcher, hooked subagents with a fresh context per ticket | A swarm of agents that talk to each other is hard to bound, test and audit |
| Skills as procedures | Each role's procedure is a versioned skill file, preloaded, with its scripts beside it | Procedure in a prompt cannot be reviewed, diffed or tested |
| Scripts, not services | Bash and `jq`, no server, nothing to host or patch | A service needs deployment and upkeep; scripts run anywhere and cost nothing |
| Policy as code | Every gate is a script with a test suite; the policy files are on the risky-paths list, so changing a rule needs a human merge | A gate that lives in a prompt can be talked out of its job |
| Identity per role | A GitHub App per role and a registry checked against `main` | Agents acting through the owner's account make every action look the same |
| Product runtime | `createAgent()` on Strands Agents, Gemini with a Groq fallback, limits, audit hooks, a kill switch and evals | One audited kit for every product instead of a new agent loop per app |

The one-page diagram and the status of each component are in the [README](README.md#architecture-one-page). The decision record with the alternatives is [Factory v1 architecture](playbook/decisions/2026-12-09-factory-v1-architecture.md).

## What is proven, and what is not

| Claim | State |
|---|---|
| A ticket goes from plan to a reviewed, tested pull request, each agent under its own identity | Works today |
| Shared context: code map, briefs, one-call starts and handoffs for every agent | Built and merged (parts a to e) |
| Shared context makes agents start faster and cheaper | **Not measured yet**: the after numbers are GH-233 |
| The eval sets are valid (cases provably fail and pass as intended) | Checked in CI |
| The agents' scores on those eval sets | **Not published yet**: no run is recorded on the eval log |
| How the agents did on a real product | Frisco: 14 Breacher PRs, 11 Sentinel-reviewed, 10 approved in round 1, 1 real catch, 1 real defect let through as non-blocking ([field record](evals/field/frisco-2026-12.md)) |
| Strict identity, enforcing attest, the merge gate | Built and tested, switched off until the v2.0 cutover |
| Minutes saved per change against doing it by hand | **Not measured yet**: the first product tickets will measure it |

## Left out on purpose

No agent-to-agent chat, no model deciding a merge, no vector store, no memory service, no container per agent, no hosted control plane, no paid tooling. The reason for each and when to reconsider: [HOW-IT-WORKS.md](HOW-IT-WORKS.md#left-out-on-purpose).
