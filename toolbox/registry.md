# Toolbox registry
Audit before adopting (skill: `audit-oss`). Pin exact versions. Verdicts: Adopt · Pilot · Hold · Reject.

| Tool | Use for | Version pinned | License | Audit date | Verdict | Notes |
|---|---|---|---|---|---|---|
| Strands Agents (`@strands-agents/sdk`, `strands-evals`) | Worker agent loop, multi-agent patterns, offline evals | pending audit | Apache-2.0 (per repo) | in progress 2026-12-04 | Adopt (after audit) | Default model is paid Bedrock: always set Gemini/Ollama explicitly. Skip AgentCore, `experimental`, Labs, Rust SDK. Audit: `audits/strands-agents.md`. |
| DuckDB (`@duckdb/node-api`) | Analytics, data scripts, Parquet/CSV/JSON, read-only Neon queries | 2.0.1 (verify at install) | MIT | pending | Adopt | Free, in-process. `@duckdb/duckdb-wasm` for in-browser (4 GB memory limit). |
| AWS Amplify (Hosting) | Alternative hosting, chosen per project | n/a (service) | n/a | pending | Adopt (conditional) | Basic plan only: $0, pauses at limits, never bills. Gate: AWS signup must not require a card (budget rule); confirm before first use. Vercel stays default. |
| AWS Athena | Serverless SQL over S3 | n/a | n/a | 2026-12-04 | Hold | No free tier (~$5/TB scanned + S3/Glue). DuckDB covers the need locally. |
