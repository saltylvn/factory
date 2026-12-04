# Strands + DuckDB pilot
One bounded Strands agent on Gemini (free tier) with one read-only DuckDB tool over `data/builds.csv`.

1. `cp .env.example .env` and set `GEMINI_API_KEY` (Google AI Studio, free tier).
2. `npm start` or `npm start -- "your question"`
3. Audit lines go to stderr; answer to stdout.

Pinned versions and usage rules: `~/Builder/toolbox/registry.md`. Next: move this pattern into one Inngest worker (agent inside a step, Inngest owns retries).
