# Multi-agent patterns (vocabulary)
Names follow Strands Agents' docs (strandsagents.com, read 2026-12-04). Map each to how I already build.

| Pattern | What it is | My equivalent |
|---|---|---|
| Agents as tools | An orchestrator calls specialist agents like tools | Orchestrator-worker (Inngest workflow + worker agents) |
| Workflow | App-defined, fixed order of steps | Inngest steps |
| Graph | Nodes + edges; parallel, conditional, cycles allowed | Evaluator loop (draft -> critique -> refine) is a small cyclic graph |
| Swarm | Agents hand off to each other autonomously | Avoid by default: hard to bound cost and trace |
| A2A | Agent-to-agent protocol across services | Only when agents run as separate services |

Agent loop: model -> tool -> observe -> repeat; stop on end_turn, max turns, or max tokens. Always set a max-iteration limit and an explicit done condition.
