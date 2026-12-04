# Adopt Strands, DuckDB, Amplify; hold Athena
Date: 2026-12-04 · Status: accepted

## Context
Wanted AWS-ecosystem skills and better agent and analytics tooling without breaking the $0 budget or the default stack.

## Decision
- **Strands Agents (TS):** agent loop inside worker agents, behind the AI adapter, Gemini set explicitly. Inngest stays the orchestrator; run a Strands agent within a step and use its hooks to checkpoint long loops.
- **DuckDB:** default for analytics and data scripts.
- **AWS Amplify:** allowed as a per-project hosting alternative on the Basic ($0) plan. Vercel remains default.
- **Athena:** hold.

## Alternatives considered
- Keep hand-rolled agent loop only: less to learn, but no shared pattern vocabulary or eval tooling.
- Athena for analytics: real AWS skill, but no free tier and no TB-scale data.

## Consequences / guardrails
- Two hosting options means a hosting choice at design time; don't mix them within one project.
- Amplify needs an AWS account: confirm signup needs no card; Basic plan only.
- Strands' defaults point at paid AWS Bedrock; a model must always be configured.
