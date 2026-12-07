# The SDLC is the Factory's core method

Date: 2026-12-07 · Status: accepted (Commander)

## Decision
The software development life cycle (SDLC) is the Factory's core principle and method. Every ticket, in every project, runs the same six-stage build loop, and each stage maps to an SDLC phase:

| Stage | SDLC phase |
|---|---|
| Plan | Planning · Requirements · Design |
| Approve | Approval (sign-off) |
| Build | Implementation |
| Review | Testing · Code review |
| Merge | Release (deploy) |
| Done | Maintenance · Monitoring |

War Room shows this loop at the top of the page, with each stage's SDLC phase, the agents working in it and live counts.

## Why
- One shared, industry-standard method makes the Factory explainable to anyone and keeps agent work predictable.
- Every stage has a gate (design doc, human approval, tests, review verdict, merge), so quality and safety don't depend on any one agent.
- It extends the earlier wording decision ([2026-12-07-sdlc-wording](2026-12-07-sdlc-wording.md)) from words to method.

## Consequences
- New skills and agents name the stage they serve; no work bypasses a stage.
- Express mode (OPS-85) may automate approval and merge for low-risk changes, but the stages stay the same.

## Alternatives considered
- **Kanban-only flow** (no named phases): simpler, but hides where the gates are.
- **Scrum sprints:** time-boxed ceremonies don't fit agents that run every 20 minutes.
