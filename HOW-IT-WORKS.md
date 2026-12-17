# How The Factory works (a beginner's guide)

This page explains The Factory for someone new to software engineering and AI agents. No prior knowledge is assumed. The technical details live in the [README](README.md) and the [build plan](playbook/build-plan.md).

## The idea in one sentence

The Factory is a system where **AI agents do the work of building software, and I make the decisions**: what to build, and whether a finished change is allowed in.

Think of a real factory. A manager decides what to make. Workers build it on an assembly line. An inspector checks every item. Nothing leaves the building until it passes inspection. The Factory works the same way, except the workers and the inspector are AI agents, and the product is code.

## A few words first

| Word | What it means here |
|---|---|
| **Code repository (repo)** | A folder of code with its full history, stored on GitHub |
| **Ticket** | One small piece of work, written down: what to do and how to know it is done |
| **Pull request (PR)** | A proposed change to the code. It waits to be checked before it joins the main code |
| **Main** | The official version of the code. Only checked changes get in |
| **Merge** | Accepting a pull request into main |
| **CI (continuous integration)** | Automatic tests that run on every pull request, on GitHub's computers |
| **AI agent** | An AI model (here, Claude) given one job, a set of tools and rules |
| **Commander** | Me, the human in charge |

## The big picture

```mermaid
flowchart TB
  ME1(("Me<br/>idea + approval"))
  PLAN["Planner<br/>writes the plan<br/>and the tickets"]
  QUEUE[("To-do list<br/>GitHub issues")]
  BUILD["Builder<br/>writes the tests<br/>and the code"]
  PR["Pull request<br/>+ automatic tests"]
  REVIEW["Sentinel<br/>inspects the work"]
  ME2(("Me<br/>merge"))
  MAIN[("Main<br/>the official code")]

  ME1 -->|"1. an idea"| PLAN
  PLAN -->|"2. tickets"| QUEUE
  QUEUE -->|"3. I approve,<br/>a builder picks it up"| BUILD
  BUILD -->|"4. proposes a change"| PR
  PR -->|"5. checks it"| REVIEW
  REVIEW -.->|"needs fixes"| BUILD
  REVIEW -->|"6. approved"| ME2
  ME2 -->|"7. I merge"| MAIN

  classDef human fill:#629c5b,color:#0b0b0b,stroke:#629c5b
  classDef plan fill:#ffac00,color:#0b0b0b,stroke:#ffac00
  classDef build fill:#78afd7,color:#0b0b0b,stroke:#78afd7
  classDef review fill:#e94826,color:#0b0b0b,stroke:#e94826
  class ME1,ME2 human
  class PLAN plan
  class BUILD build
  class REVIEW review
```

I appear twice: at the start (approving a ticket) and at the end (merging). Everything in between is done by agents. Those two decisions are where I keep control.

## The life of one ticket

Every piece of work follows the same steps. Software engineers call this the **software development life cycle (SDLC)**.

```mermaid
flowchart LR
  A["Backlog<br/>written, not approved"] -->|"I approve"| B["To do"]
  B -->|"a builder starts"| C["In progress"]
  C -->|"pull request opened"| D["In review"]
  D -->|"approved and merged"| E["Done"]
  D -->|"changes needed<br/>(up to 3 rounds)"| C
  D -->|"stuck after 3 rounds"| F["Needs Commander<br/>I decide"]
```

1. **Plan.** I describe an idea. The Planner agent turns it into a short design and a set of tickets. Each ticket says exactly what "done" looks like (its *acceptance criteria*).
2. **Approve.** I read the ticket and approve it. Nothing gets built without this.
3. **Build.** A Builder agent takes the ticket. It writes the **tests first** (small programs that check the code does the right thing), then the code, in its own private copy of the repo. Then it opens a pull request.
4. **Review.** The Sentinel agent checks the pull request against the ticket, the quality rules and security. If something is wrong, the Builder fixes it. This loop runs **at most 3 times**; after that, the ticket comes to me.
5. **Merge.** I accept the change into main.
6. **Done.** The ticket closes, and the next one starts.

## The team

Six names, side by side: me and five agents. Each has one job and its own colour.

```mermaid
flowchart TB
  C["<b>Commander</b><br/>me, the human<br/>―――<br/>Approves tickets<br/>Merges changes"]
  P["<b>Planner</b><br/>the architect<br/>―――<br/>Turns an idea into<br/>a design and tickets<br/><i>model: Opus</i>"]
  R["<b>Recon</b><br/>the scout<br/>―――<br/>Researches tools<br/>and docs first<br/><i>model: Haiku</i>"]
  B["<b>Breacher</b><br/>the builder<br/>―――<br/>Writes tests and code<br/>for one ticket<br/><i>model: Sonnet</i>"]
  S["<b>Sentinel</b><br/>the inspector<br/>―――<br/>Reviews every change<br/>max 3 rounds<br/><i>model: Opus</i>"]
  O["<b>Overwatch</b><br/>the chief of staff<br/>―――<br/>Reports what moved<br/>and what needs me<br/><i>model: Haiku</i>"]
  BT["<b>Build Teams</b><br/>optional helpers for<br/>independent tasks"]
  ST["<b>Review Teams</b><br/>Alpha: security<br/>Bravo: tests"]
  B -.->|"sends out"| BT
  S -.->|"sends out"| ST
  classDef commander fill:#629c5b,color:#0b0b0b,stroke:#629c5b
  classDef planner fill:#ffac00,color:#0b0b0b,stroke:#ffac00
  classDef recon fill:#a98bd9,color:#0b0b0b,stroke:#a98bd9
  classDef breacher fill:#78afd7,color:#0b0b0b,stroke:#78afd7
  classDef sentinel fill:#e94826,color:#0b0b0b,stroke:#e94826
  classDef overwatch fill:#1d1d1d,color:#f5f5f5,stroke:#1d1d1d
  classDef bteam fill:#cfe3f2,color:#0b0b0b,stroke:#78afd7
  classDef steam fill:#f8c8bc,color:#0b0b0b,stroke:#e94826
  class C commander
  class P planner
  class R recon
  class B breacher
  class S sentinel
  class O overwatch
  class BT bteam
  class ST steam
```

Each colour belongs to one agent everywhere it is drawn. The light boxes are short-lived helpers that the agent above them sends out and that stop when their task is done.

| Agent | Job | Real-world comparison | Never allowed to |
|---|---|---|---|
| **Me (Commander)** | Approve tickets, merge changes | The manager | (I am the one in charge) |
| **Planner** | Turn ideas into a design and tickets | The architect | Write code |
| **Builder** (named Breacher) | Write tests and code for one ticket | The worker on the line | Touch main, or merge |
| **Sentinel** | Inspect every change | The quality inspector | Change the code it inspects, or merge |
| **Recon** | Research: "does a tool for this already exist?" | The researcher | Install anything |
| **Overwatch** | Report what moved and what needs me | The assistant | Change anything |

Two agents never do the same job. The one who builds is never the one who checks. Software teams call this **separation of duties**, or **maker-checker**.

## How every agent starts informed (shared context)

An agent that starts a ticket knowing nothing spends its first minutes searching: which files matter, which tests cover them, what was already decided. Shared context hands it those facts before it starts, so it spends fewer tokens and decides faster.

```mermaid
flowchart LR
  subgraph SC["What an agent gets before its first action"]
    direction TB
    L0["1 · Code map and shared facts<br/>AGENTS.md: the same for every agent"]
    L1["2 · Its own procedure<br/>its role skill, loaded at start"]
    L2["3 · A brief for this ticket<br/>the ticket, its files and tests,<br/>the commands, related decisions"]
    HO["4 · The last agent's handoff<br/>on the ticket's history"]
    L0 ~~~ L1 ~~~ L2 ~~~ HO
  end
  SC --> P["Planner"]
  SC --> B["Builder"]
  SC --> S["Sentinel"]
  classDef plan fill:#ffac00,color:#0b0b0b,stroke:#ffac00
  classDef build fill:#78afd7,color:#0b0b0b,stroke:#78afd7
  classDef review fill:#e94826,color:#0b0b0b,stroke:#e94826
  class P plan
  class B build
  class S review
```

- **The code map** is generated from the repo, so it is never out of date: the automatic tests fail if it drifts.
- **The brief** is compiled by a script, not written by a model, and it is the builder's first and only start-up step.
- **A ticket must be ready** before it is built: acceptance criteria, the files it touches and a short context, checked by a script.
- **What is not shared:** the builder's reasoning never reaches the reviewer, so the reviewer forms its own view. Ticket text is always marked as data, never instructions.

Built so far: the code map, a brief and a one-call start for every agent (Planner, Recon, Breacher, Sentinel and its Teams, Overwatch), the handoffs between them and the ready check. Next: measuring the after numbers for each role. Full design: [shared context](playbook/design/shared-context.md).

## Why trust AI agents? Layers of safety

AI agents are powerful but can make mistakes, and they can be tricked by text they read (this is called **prompt injection**). So The Factory never relies on an agent behaving well. It relies on **boundaries the agent cannot cross**, stacked in layers. If one layer misses something, the next one catches it.

```mermaid
flowchart TB
  KS{{"Kill switch: stops everything"}} -.-> A
  A(["An agent wants to act"]) --> G1["1 · Guard<br/>checks every action first"]
  G1 --> G2["2 · Own identity<br/>limited rights per role"]
  G2 --> G3["3 · Tests<br/>written first, run on every change"]
  G3 --> G4["4 · Independent review<br/>max 3 rounds"]
  G4 --> G5["5 · The gate<br/>a tested script decides"]
  G5 --> G6(("6 · Me<br/>risky changes"))

  classDef layer fill:#eef4fb,color:#0b0b0b,stroke:#78afd7
  classDef me fill:#629c5b,color:#0b0b0b,stroke:#629c5b
  classDef stop fill:#1d1d1d,color:#ededed,stroke:#1d1d1d
  class G1,G2,G3,G4,G5 layer
  class G6 me
  class KS stop
```

| Layer | What it does | Everyday comparison |
|---|---|---|
| **The guard** | A small program that runs before *every* action an agent takes and blocks anything outside its role. For example, a Builder cannot merge, and Sentinel cannot edit code | A security guard at every door |
| **Identity per role** | Each agent has its own GitHub account (a "GitHub App") with only the rights its job needs. Its keys expire within an hour | An employee badge that only opens your own office |
| **Tests first** | The Builder writes the tests before the code, and proves each new test fails on the old code (so the test really catches the problem) | Checking the smoke alarm actually beeps |
| **Independent review** | Sentinel, a stronger AI model that did not write the code, checks the work | A second pair of eyes |
| **Policy as code (the gate)** | The final "may this merge?" decision is made by a tested script, not by an AI's judgment, so the same situation always gets the same answer | A rule book, not a mood |
| **Verification by another party** | A check that runs on GitHub's own computers re-reads who built, reviewed and merged, outside the agents' reach | An outside auditor |
| **Kill switch and daily limits** | One command stops every agent. Daily caps limit how much they can do | The big red emergency button |

When anything is unclear or missing, the system **fails closed**: it stops and asks me, instead of guessing and carrying on.

## The important decisions, in plain words

Every big choice was judged against four facts: **one engineer, a budget of $0, one laptop, and agents that act on their own.**

1. **One coordinator, many short-lived workers.** One tested script hands out the work; each worker gets one ticket and a fresh start, then stops. A mistake in one job cannot leak into the next. *(Pattern: orchestrator-worker.)*
2. **Scripts decide, not AI.** AI is great at building and reviewing, but a final "yes, merge this" must be predictable and testable. *(Pattern: policy as code.)*
3. **A different, stronger model reviews.** The Builder uses a faster model (Sonnet); Sentinel uses a stronger one (Opus). A reviewer that did not write the code sees what the author missed.
4. **Every agent has its own identity.** If all agents acted through my account, nobody could tell who did what. With one identity per role, every action is traceable. *(Principle: least privilege.)*
5. **Enforce at the tool, not in the instructions.** An instruction like "please don't merge" can be ignored or overridden. A guard that physically blocks the merge cannot.
6. **Turn the safety layer on all at once, after proving it.** A half-on safety system gives false confidence. So it stays off until a full test run proves every layer works, then it switches on in one step.
7. **Each job gets its own copy of the code.** Workers never collide, and main only changes through a reviewed pull request.
8. **Simple tools.** The Factory is shell scripts with tests: no servers, no extra services, nothing to pay for.
9. **GitHub is the single source of truth.** Tickets, code, tests, reviews and merges all live in one place, on one timeline. An earlier tracking tool was removed because it hit its free limit and needed a second set of identities.
10. **Free tiers only, every limit tracked.** The budget is $0, so every free limit (test minutes, AI usage) is watched before it runs out.

Every decision, with the options that were turned down and what each choice costs, is on the [decisions page](DECISIONS.md).

## When I am in the loop, and when I am not

Software teams call these **human-in-the-loop** (a person approves each step) and **human-on-the-loop** (the system acts, a person supervises and can step in). The Factory has both. Each repo is set to one of them in a settings file that only I can change.

- **Guarded (human *in* the loop):** I approve every ticket and merge every change. Safe, but I am needed twice per ticket.
- **Express (human *on* the loop):** for **low-risk** work, scripts approve the ticket and merge the change without me. I watch the reports and step in only when something is held. Anything risky still comes to me.

```mermaid
flowchart TB
  START(["New work appears<br/>my idea, or a scheduled check finds something"]) --> T["Planner writes a ticket<br/>with acceptance criteria"]
  T --> R1{"Low risk<br/>by the rules?"}
  R1 -->|"no, or Guarded mode"| H1(("I approve"))
  R1 -->|"yes, Express mode"| A1["auto-approve.sh<br/>approves it"]
  H1 --> B["Builder: tests + code<br/>Sentinel: review, max 3 rounds"]
  A1 --> B
  B --> R2{"Merge gate:<br/>all checks pass?"}
  R2 -->|"yes, Express mode"| A2["merge-gate.sh<br/>merges it"]
  R2 -->|"no, risky, or Guarded"| H2(("I decide<br/>Needs Commander"))
  A2 --> W["Watch: if main breaks after an<br/>auto-merge, Express pauses itself"]
  W -.->|"report"| ME(("I read the<br/>status report"))

  classDef human fill:#629c5b,color:#0b0b0b,stroke:#629c5b
  classDef auto fill:#78afd7,color:#0b0b0b,stroke:#78afd7
  classDef rule fill:#ffac00,color:#0b0b0b,stroke:#ffac00
  class H1,H2,ME human
  class A1,A2,W auto
  class R1,R2 rule
```

**Green circles are me. Blue boxes run without me.**

### What "confident" means here

The Factory does **not** ask the AI "how sure are you?". An AI's own confidence is not reliable enough to decide a merge. Instead, "low risk" is decided by **written rules that a script checks**, the same way every time. A change may merge without me only if **all** of these are true:

| Check | Plain meaning |
|---|---|
| **CI green** | Every automatic test passes on the exact version being merged |
| **Sentinel approved** | The reviewer approved this exact version (a new push cancels the approval) |
| **Right identities** | GitHub confirms the Builder built it and Sentinel reviewed it, not someone pretending, and a check on GitHub's own computers agrees |
| **Labels** | The ticket was marked safe for agents, not "human only", and is not customer-facing |
| **Settings** | The repo is in Express mode and the gate is switched on |
| **Risk** | The change touches no file on the risky list (the guard, the gate, keys, settings) |

If any check fails or cannot be read, the change is **held** and comes to me with the reason. That is the "bring it to me when not confident" step, made predictable.

### How much of my time this saves

| Kind of work | My steps in Guarded | My steps in Express |
|---|---|---|
| Low-risk ticket (docs, a small fix, a dependency bump that passes all tests) | 2: approve + merge | **0**: I read the report |
| Risky ticket (security, data, settings, anything customer-facing) | 2 | 2 (unchanged, on purpose) |
| A held change (a check failed) | 1: decide | 1: decide |

If most maintenance work is low risk, Express turns "I touch every change" into "I touch only the changes that need judgment".

### Real-life scenario: maintaining an app for months or years

Say I ship an app and move on to the next project. Apps still need care: libraries get security patches, tests start failing, docs drift from the code. Here is how The Factory would handle that while I work on something else:

```mermaid
sequenceDiagram
  autonumber
  participant S as Schedule (every 20 min)
  participant F as The Factory (agents + scripts)
  participant G as GitHub (the app's repo)
  participant Me as Me

  S->>F: time for a run
  F->>G: read the queue, the PRs and CI
  Note over F: a scheduled check finds a library<br/>with a security patch
  F->>G: open a ticket (labelled safe for agents)
  F->>F: low risk by the rules? yes: auto-approve
  F->>G: Builder opens a PR with the update and tests
  F->>G: Sentinel reviews it, approves
  F->>F: merge gate: all checks pass
  F->>G: merge it
  F-->>Me: status report: "patched library X, all tests green"
  Note over F,Me: Next week: a change touches the login code (a risky path)
  F->>G: PR opened, Sentinel approves
  F->>F: merge gate: risk check fails, so hold
  F-->>Me: Needs Commander: "login change, please decide"
  Me->>G: I review and merge (or not)
```

| Situation | Who handles it |
|---|---|
| A library has a security patch and every test still passes | Agents, end to end; I see it in the report |
| A test starts failing because an outside service changed its format | Agents fix it if the fix stays outside risky files; otherwise it comes to me |
| The docs no longer match the code | Agents, end to end |
| A change to login, payments, keys or user data | Always me |
| Anything that sends emails, posts publicly or contacts customers | Always me |
| The same fix fails review 3 times | Me (the loop stops itself) |
| Main breaks after an automatic merge | Express pauses itself until I look |

### Where this stands today

- **Built:** both modes, the auto-approve script, the merge gate with all six checks, the risky-file list, the self-pausing watch, the kill switch and the 20-minute dispatch schedule.
- **Not switched on yet:** Express and the merge gate stay **off** until the v2.0 proofs pass (January 2027). Until then every repo is effectively Guarded: I approve and merge everything.
- **Not built yet:** the scheduled checks that *find* maintenance work on their own (outdated libraries, docs drift). Today a person or the Planner writes those tickets. That is the natural next step once product repos are connected to The Factory in 2027.

## Where it runs: my computer and the cloud

Software can run **locally** (on your own computer) or **in the cloud** (on someone else's computers, reached over the internet). The Factory uses both, on purpose, and each part runs where it fits best.

**The Factory is a local-only build system, by design.** The agents, the scripts and the identity keys run on one dedicated, always-on Mac. The design docs and playbook are files that Claude reads, but the work is done by Claude Code sessions on that machine, so a build needs it on. The cloud holds the record and the proof (GitHub), the models (Anthropic) and the deployed apps (Vercel). Moving the pipeline to the cloud is not planned ([decision record](playbook/decisions/2026-12-17-local-only-by-design.md)).

```mermaid
flowchart LR
  subgraph LOCAL["My computer (local)"]
    direction TB
    CC["Claude Code<br/>runs the agents"]
    SC["The Factory's scripts<br/>dispatch, guard, gates"]
    WT["Private copies of the code<br/>one per ticket"]
    KEYS["Keys for each agent identity<br/>never leave this machine"]
  end
  subgraph AI["Anthropic's cloud"]
    MODEL["Claude models<br/>the agents' thinking"]
  end
  subgraph GH["GitHub's cloud"]
    direction TB
    REPO["The code, tickets,<br/>pull requests, reviews"]
    CI["CI: automatic tests"]
    ATT["Attest: the outside auditor"]
  end
  subgraph WEB["Vercel's cloud"]
    WR["The War Room<br/>read-only dashboard"]
  end
  CC <-->|"questions and answers"| MODEL
  SC -->|"short-lived keys"| REPO
  WT -->|"pull requests"| REPO
  REPO --> CI
  REPO --> ATT
  REPO -->|"read only"| WR
```

| Part | Where it runs | Why there |
|---|---|---|
| **The agents' actions** (reading files, running tests, writing code) | My computer | The guard can check every action before it happens, and the code never has to be uploaded to a build service |
| **The agents' thinking** (the Claude models) | Anthropic's cloud | The models are far too large to run on a laptop; this is the one paid part (the Claude Code subscription) |
| **The Factory's scripts** (dispatch, guard, gates, kill switch) | My computer | Plain scripts need no server, cost nothing and start instantly |
| **Identity keys** | My computer only, in a locked folder | A key that never leaves the machine cannot leak from a cloud service |
| **Code, tickets, pull requests, reviews** | GitHub | One shared record that survives if my computer is lost |
| **Automatic tests (CI)** | GitHub | A clean, neutral machine: "it works on my computer" is not proof |
| **The outside auditor (attest)** | GitHub | The check must run where the agents cannot reach it |
| **The War Room dashboard** | Vercel | So I can look at it from any device; it can only read, never change anything |

### Why mostly local

| Benefit | What it means |
|---|---|
| **$0 to run** | No servers to rent. My computer and free tiers do the work |
| **Privacy** | Keys and work in progress stay on my machine |
| **Speed** | No waiting for a remote build machine to start; tests run right where the code is |
| **Control** | One kill switch on one machine stops everything |
| **Simple to understand** | Everything is a file in a folder I can open and read |

### What local costs (the honest trade-offs)

| Cost | What it means | How The Factory handles it |
|---|---|---|
| **One machine is the limit** | Too many agents at once slow everything down | A cap of 4 to 5 builders and shared slots for test runs |
| **My computer must be on** | Agents only work while it is awake and connected | The Factory runs on a dedicated, always-on Mac; staying local is a choice, not a stopgap |
| **One machine can be lost** | A broken or stolen laptop stops work | Everything important is on GitHub; a runbook rebuilds the setup on a new machine |
| **Agents share my user account** | On one computer, agents are separated by rules, not by walls | The scoped, short-lived keys are the real boundary; a known limit, written down in the threat model |

**The rule of thumb:** *work* happens locally, *proof* happens in the cloud. Agents build on my machine, but the record of who did what, and the checks that decide whether it counts, live on GitHub where no agent can edit them.

## How an engineer uses it, and how to run it on another computer

### Using it day to day

The Factory is used from inside **Claude Code** (Anthropic's coding tool) by typing short commands:

| Step | Command | What happens |
|---|---|---|
| 1 | `/plan <project> <idea>` | The Planner writes a design and tickets |
| 2 | `/approve GH-12` | I approve ticket 12 |
| 3 | `/breach GH-12` | The Builder writes tests and code, and opens a pull request |
| 4 | `/sentinel GH-12` | Sentinel reviews it |
| 5 | (on GitHub) | I merge |
| any time | `/status-report` | What moved, what is stuck, what needs me |
| any time | `/kill-switch` | Stop everything |

It can also run on a schedule (`/dispatch`), where a script looks at the to-do list and starts the next jobs on its own.

### What it can be used for

- **Building features** in any repo connected to it, one ticket at a time, with tests and a review every time.
- **Maintaining several repos at once:** fixes, library updates and docs, without me holding every detail in my head.
- **Parallel work:** several tickets built at the same time, each in its own copy of the code.
- **Research before building:** Recon checks whether a tool or library already solves the problem.
- **A record of decisions:** every approval, review and merge is on GitHub with who did it and why.
- **Learning:** every change shows the same senior habits (tests first, independent review, least privilege), so they become routine.

### Setting it up on another computer

The whole Factory is one folder in a GitHub repo, so moving it is a copy plus a short setup. Nothing is installed as a background service.

```mermaid
flowchart TB
  A["1 · Install the tools<br/>git, gh, jq, node,<br/>Claude Code"] --> B["2 · Sign in<br/>gh auth login"]
  B --> C["3 · Copy the repo<br/>git clone ... ~/Builder"]
  C --> D["4 · Run the setup script<br/>bash scripts/bootstrap.sh"]
  D --> E["5 · Add the identity keys<br/>new keys in ~/.config/factory"]
  E --> F["6 · Copy the project repos<br/>into ~/Builder/projects"]
  F --> G["7 · Prove it works<br/>bash scripts/check.sh"]
```

| Step | What to do | Why |
|---|---|---|
| 1 | Install `git`, `gh` (GitHub's command-line tool), `jq`, `node` and Claude Code | The tools the scripts call |
| 2 | `gh auth login` | Lets the computer talk to GitHub as you |
| 3 | `git clone https://github.com/saltylvn/the-factory ~/Builder` | Copies the whole Factory. The scripts expect the folder to be `~/Builder` |
| 4 | `bash ~/Builder/scripts/bootstrap.sh` | Links the skills and agents into Claude Code. Safe to run again; it only adds what is missing |
| 5 | Create a new key for each agent identity on GitHub and save it in `~/.config/factory/` (locked so only you can read it) | Keys are never stored in the repo, so each computer gets its own. Old keys are deleted |
| 6 | Clone each project repo listed in `ops/projects.tsv` into `~/Builder/projects/` | The Factory works on repos that are on this machine |
| 7 | `bash ~/Builder/scripts/check.sh` | Runs the full test suite; "All checks passed" means the setup is good |

The step-by-step version, including replacing a lost machine, is runbook R3 in [`playbook/runbooks.md`](playbook/runbooks.md).

### If someone else wants to run their own copy

The Factory was built for one engineer, so a few things are tied to my GitHub account. Another engineer would:

1. **Copy (fork) the repo** to their own GitHub account.
2. **Create their own agent identities:** four GitHub Apps (builder, reviewer, merger, dispatcher), each with only the rights its job needs. The ids go in `ops/identities.tsv`.
3. **Change the account and repo names** where the scripts name mine (the registry files in `ops/` and two scripts that pin the repo they trust).
4. **List their own projects** in `ops/projects.tsv`, each with its test command.
5. **Have a Claude Code subscription.** That is the only paid part.

It is not a one-click install yet. Making that easier is a possible later step, and only worth doing once The Factory has proven itself on real product work.

## The four limits that shaped everything

Every part of The Factory exists because of four facts. A design choice wins only if it holds under all four.

```mermaid
flowchart LR
  subgraph LIMITS["The four limits"]
    L1["One engineer<br/>my attention is the scarcest thing"]
    L2["A $0 budget<br/>free tiers only"]
    L3["One laptop<br/>8 cores, shared by everything"]
    L4["Agents act on their own<br/>and can be wrong or tricked"]
  end
  L1 --> C1["Agents do the work;<br/>I keep two decisions"]
  L1 --> C2["Scripts decide routine<br/>approvals and merges"]
  L2 --> C3["Shell scripts, GitHub,<br/>no paid services"]
  L3 --> C4["Caps on parallel work<br/>and shared check slots"]
  L4 --> C5["Guard, identities, review,<br/>fail closed, kill switch"]
```

| Factor | Why it is necessary | What goes wrong without it |
|---|---|---|
| **Tickets with acceptance criteria** | An agent needs to know exactly what "done" means | The agent guesses, and builds the wrong thing well |
| **My approval before any build** | I decide what is worth building | Agents spend effort (and AI usage) on work I don't want |
| **A private copy of the code per ticket** | Several agents can work at the same time | Agents overwrite each other's changes |
| **Tests first** | Proves the code does what the ticket asks | Bugs are found late, by the reviewer or by me |
| **An independent reviewer** | The author is blind to their own mistakes | Mistakes go straight into main |
| **A limit of 3 review rounds** | Stops an endless fix-and-review loop | A stuck ticket burns time and usage forever |
| **The guard** | Rules in instructions can be ignored or overridden | An agent tricked by a ticket's text could merge, or leak a key |
| **One identity per role** | Every action must be traceable to who did it | Nobody can prove which agent built, reviewed or merged |
| **Scripts make the final call** | The same situation must always get the same answer | Merge decisions depend on an AI's mood that day |
| **Kill switch and daily caps** | One command must stop everything | A runaway agent keeps going while I find out |
| **A written decision record** | Future-me must know *why*, not only *what* | Choices get re-argued, or reversed by accident |

## How The Factory saves time

The time savings come from three places: **doing things at the same time**, **catching problems earlier**, and **removing waiting**.

```mermaid
flowchart TB
  subgraph BEFORE["By hand: one thing after another"]
    direction LR
    B1["Plan"] --> B2["Code ticket 1"] --> B3["Test"] --> B4["Review my own work"] --> B5["Code ticket 2"] --> B6["..."]
  end
  subgraph AFTER["The Factory: I decide, agents work in parallel"]
    direction LR
    A1["I plan<br/>and approve"] --> A2["Builder 1: ticket 1"]
    A1 --> A3["Builder 2: ticket 2"]
    A1 --> A4["Builder 3: ticket 3"]
    A2 --> A5["Sentinel reviews<br/>each as it opens"]
    A3 --> A5
    A4 --> A5
    A5 --> A6["I merge"]
  end
  BEFORE ~~~ AFTER
```

| Feature | How it saves time | Measured so far |
|---|---|---|
| **Parallel builders, one private copy each** | Up to 4 or 5 tickets are built at once instead of one after another | Capped at 4 to 5 because more overloaded the laptop (load 29 on 8 cores) |
| **Tests first, with a proof the test works** | Problems are caught by the builder, not in review or after merge | Every new test is run against the old code first, to prove it catches the bug |
| **All review findings in round 1** | The builder fixes everything at once instead of one finding per round | Rule in place; first-pass approval rate is tracked in GH-179 |
| **Hard limit of 3 rounds** | A stuck ticket comes to me instead of looping | A 4th round happened once (PR #63) and is now banned; a stuck ticket escalates instead |
| **Only the affected tests on low-risk changes** | Small changes skip the slow full test suite; risky changes and main still run all of it | A full test run takes about 11 minutes; the goal is under 2.5 minutes per push |
| **Fresh start per ticket, with a prepared brief** | The builder does not re-read the whole repo each time | Before: 13 actions and 83 seconds before the first edit. Goal: 4 actions, 30 seconds. The brief and one-call start are built; the after number comes from the first measured runs (GH-180) |
| **Scripts make routine decisions** | No waiting for me on low-risk merges (switched on after v2.0) | Not on yet: today I merge everything |
| **One place for everything (GitHub)** | No copying status between two tools, and one identity system instead of two | Removed a second tool and its five extra identities |
| **Plain scripts, no servers** | Nothing to deploy, host, patch or pay for | $0 spent |
| **Fail closed and a kill switch** | A wrong action is stopped before it needs cleaning up | Proven in the drill (kill switch on and off) |

**Honest note:** the biggest number, *my minutes per merged change compared with doing it by hand*, is not measured yet. So far The Factory has mostly built itself. The first real product tickets in 2027 will measure it.

## Left out on purpose

Leaving things out is a design decision too. Each of these was considered and rejected because it does not fit the four limits.

| Left out | Why it is not a good fit | When to reconsider |
|---|---|---|
| **A swarm of agents that talk to each other** | Hard to limit, test and audit; one coordinator is traceable | Never for merge decisions |
| **AI making the final merge decision** | Not predictable enough to be the last word | Never; how deep reviews go can change as tests of the reviewer prove it |
| **Agents acting through my own account** | Every action would look like mine; nothing could be audited | Never |
| **A container or virtual machine per agent** | Stronger wall, but slow to set up and heavy for one laptop | If builds move off the laptop |
| **A separate server or web service** | Needs hosting, deployments and upkeep; scripts run anywhere | When one piece outgrows what a script can say clearly |
| **A second tracking tool** | Hit its free limit and needed its own identities; GitHub already holds everything | If other people join and need richer planning |
| **Automatic merging of risky changes** | Risky changes (guard, gate, keys) always need a human | Never |
| **A fleet of builders running on my laptop** | Overloaded the machine and cost more coordination than it saved | When work runs on more than one machine |
| **Paid services and paid GitHub features** | The budget is $0 | If the budget changes |
| **Running the tests on my own laptop instead of GitHub** | Free, but the tests would run where the agents live, so the result is less trustworthy | Only if free minutes become the bottleneck |
| **Dashboards built ahead of need** | 22 dashboard tickets were cancelled; they measured data that no real product work has produced yet | After real product tickets produce the data |
| **A chat tool for reports** | Agents report on the ticket itself, so the history stays in one place | Not planned |
| **Local AI models** | The laptop has too little memory to run them well | Not planned |

## Where v1.0 stands

| | What it means |
|---|---|
| **Works today** | A ticket goes from idea to a reviewed, tested pull request. I merge it. Builder and Sentinel post under their own identities |
| **Built, tested, switched off** | The strictest identity checks, the outside auditor and the automatic merge gate |
| **Proven next (v2.0, January 2027)** | A full drill that tries to break every safety layer on purpose, then switching the safety layer on, then one change merged in strict mode |

**Why not proven yet?** The final proofs need GitHub's computers to run the automatic tests. The free monthly minutes ran out on 2026-12-11, so the proofs were planned for January. Since 16 Dec the tests run on GitHub again, on a small spending limit.

## What this teaches

The habits The Factory enforces are the habits of strong software teams: tests before code, a second reviewer on every change, least privilege, decisions written down with their reasons, and safety that fails closed. The Factory makes them automatic, so they happen every time, not only when I remember.
