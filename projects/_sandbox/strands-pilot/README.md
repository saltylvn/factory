# Strands + DuckDB pilot
One bounded Strands agent on Gemini (free tier) with one read-only DuckDB tool over `data/builds.csv`.

1. `cp .env.example .env` and set `GEMINI_API_KEY` (Google AI Studio, free tier).
2. `npm start` or `npm start -- "your question"`
3. Audit lines go to stderr; answer to stdout.
4. `npm test` runs the unit tests (no network). `npm run evals` runs the live evals at temperature 0: each case passes at 2 of 3 attempts and stops early once settled, about 25–55 free-tier model calls per run. Run both profiles: `AGENT_PROFILE=private npm run evals`.
5. Providers fail fast (30s timeout, no SDK retries) so the router falls back instead of hanging; the Gemini free tier allows about 20 requests/day per model, so `quality` runs often answer from Groq once it's spent. The audit log shows which model answered.

Pinned versions and usage rules: `~/Builder/toolbox/registry.md`. Next: move this pattern into one Inngest worker (agent inside a step, Inngest owns retries).
