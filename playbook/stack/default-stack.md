# Default stack

Moved from global CLAUDE.md on 2026-12-04. Use unless a project's CLAUDE.md says otherwise.

- Architecture: modular monolith, strict module boundaries; one adapter per external API (hexagonal).
- Language: TypeScript (strict), built on JavaScript. Python only for data/ML scripts when clearly better.
- Framework: Next.js (frontend + API routes). Hosting: Vercel.
- Styling: Tailwind CSS v4 with the Atlas look (see "Design" below).
- Database: Neon Postgres (pgvector for embeddings).
- Workflows, background jobs, cron: Inngest.
- Auth: Better Auth.
- AI models: Gemini free tier for now, via one AI adapter switched by config. Claude API (billed separately from Claude Code) is secondary, only when scaling and I approve the cost.
- Web scouting: Firecrawl by default; Browserbase only for login/click sites, via one dedicated agent on a low-frequency schedule (e.g., weekly).
- Code and CI: GitHub; Actions runs type checks, lint, and tests on every PR.
- Environments: Vercel preview per branch, production on main; Neon branch per preview.
- Observability: Sentry for errors; Inngest run history for workflow tracing.
- Analytics and data scripts: DuckDB (`@duckdb/node-api`), in-process; read Neon read-only via the postgres extension.
- Agent runtime: Strands Agents TypeScript SDK (`@strands-agents/sdk`) inside worker agents, model set explicitly to Gemini via the AI adapter; offline evals with `strands-evals` (Python).
- Hosting alternative: AWS Amplify, Basic plan only ($0, pauses at limits), chosen per project at design time. Vercel stays the default.

Pinned versions and audit status: `~/Builder/toolbox/registry.md`. Why: `~/Builder/playbook/decisions/2026-12-04-adopt-strands-duckdb-amplify.md`.

## Not adopted
- AWS Athena: no data at S3/TB scale; Athena runs on DuckDB now, so DuckDB locally builds the same skill at $0. Revisit for a client already on AWS.
