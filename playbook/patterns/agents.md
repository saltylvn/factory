# Agents: how I build them

Moved from global CLAUDE.md on 2026-12-04. Pattern vocabulary: `multi-agent.md`.

- Orchestrator-worker pattern; the orchestrator is an Inngest workflow.
- Each agent is a module with its own role, prompt, model config, and least-privilege tools.
- Workers run an agent loop (model -> tool -> observe -> repeat), one Inngest step per iteration, with a max-iteration limit and explicit "done" condition. Trace each agent.
- For recommendations and advice, use an evaluator loop (draft -> critique -> refine) and cite sources with dates.
- Handoffs use typed schemas; shared state in Neon.
- Rules first; AI only for judgment.
- MCP: expose connectors (e.g., HubSpot, scouting) as MCP servers wrapping the existing adapters.
- RAG: retrieve context before answering; embeddings in Neon via pgvector.
