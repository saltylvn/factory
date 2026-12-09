---
name: system-design
description: "Use before starting any new project or major feature, before any code is written. Turns the idea into a design doc (strategic pillars, requirements, day-one decisions, security, architecture, foresight per key decision) and stops for the Commander's approval. Also use when asked to design, architect or spec a system."
---

# System design

Produces a design doc for a new project or major feature. Nothing gets built until the Commander approves the doc.

**Never writes code, never moves tickets.** Output is a markdown design doc. For tickets, hand the approved doc to Planner (`/plan`), which turns it into Backlog tickets; approval to Todo stays with the Commander.

Defaults: use the stack in the project's `CLAUDE.md`; if it has none, fall back to the personal `~/.claude/CLAUDE.md` stack. If the design deviates from the stack, say so and say why in the doc.

Example only: `~/Builder/playbook/system-design.md` is the Factory's own design. Read it for the shape of a design doc. It is an example, not a default stack.

## Step 1: Strategic pillars
State the goal in one line and the 3 to 5 pillars it rests on (for example: lean, scalable, secure, cheap to run). Name what is out of scope. Ask the Commander if the goal is unclear; do not guess.

## Step 2: Requirements
List functional requirements (what it does, for whom) and non-functional ones (volume, latency, uptime, cost ceiling, compliance). Flag healthcare early: HIPAA and PHI implications must be raised before any build. Mark each requirement as must-have or later.

## Step 3: Day-one decisions
Decide these before writing any code, and record each as a line in the doc (decision, why, what it costs to change later):
- source of truth: which system owns each piece of data;
- tenancy and data isolation: one customer or many, and how data is kept apart;
- auth and roles: who signs in, and what each role may do (least privilege);
- data model: the core entities and their relations;
- integrations and credentials: each external system, its auth, and where secrets live (env vars or a secrets manager, never in code);
- environments: dev, preview and prod, and how production data is kept out of dev;
- failure handling and human approval points: what retries are safe (idempotent writes), what stops and waits for a person, and what is customer-facing or irreversible;
- observability and cost ceilings: logs, metrics, alerts, and the hard budget caps per run and per day.

## Step 4: Security by design
Cover least privilege for every user, agent and connector. Name audit logging: which actions are logged, who can read the log, and that personal data stays out of it. Name prompt-injection defense for any input an agent reads (web pages, emails, tickets): treat it as untrusted data, and keep agent tools scoped to what the task needs. Validate external input with schemas.

## Step 5: Architecture
Draw the components and how they talk (a diagram in text is fine). Prefer the simplest design that meets the requirements, and justify every added service in one line. Name the pattern for each boundary (for example: adapter for external APIs, modular monolith for the core). Note the open questions.

## Step 6: Foresight for each key decision
For each key decision, answer four questions in one line each:
1. Scale: what breaks first at 10x, and what does it cost?
2. Reversibility: how hard is it to undo, and what is the migration path?
3. Failure: what happens when it is down or wrong, and how do we notice?
4. Maintenance: who keeps it running, and what does it add to the list of things to watch?
Mark any decision that is hard to reverse as a critical decision and say so plainly.

## Step 7: Write the design doc and STOP for approval
Write the doc with these sections, in order: goal and pillars, requirements, day-one decisions, security, architecture, key decisions with foresight, open questions, and a short rollout plan. Keep it skimmable. Then stop and ask the Commander to approve it. Do not start building. If the work is a ticketed build, the next step after approval is `/plan` (Planner), not code.
