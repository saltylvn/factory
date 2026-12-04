# Toolbox registry
Audit before adopting (skill: `audit-oss`). Pin exact versions. Verdicts: Adopt · Pilot · Hold · Reject.

| Tool | Use for | Version pinned | License | Audit date | Verdict | Notes |
|---|---|---|---|---|---|---|
| Strands Agents (`@strands-agents/sdk`, `strands-evals`) | Worker agent loop, multi-agent patterns, offline evals | 1.28.0 (+ `@google/genai` 2.32.0; peer is ^2.6, not 3.x) | Apache-2.0 | 2026-12-04 | Adopt via pilot | Rules: explicit `GoogleModel` object (string/omitted model = paid Bedrock); `limits` on every invoke; `DefaultModelRetryStrategy({ maxAttempts: 1 })`; `printer: false`; never construct decision models or host-exec tools; `VercelModel` needs AI SDK provider v3, not v4. Checkpointing is experimental. Pilot: `projects/_sandbox/strands-pilot`. Audit: `audits/strands-agents.md`. |
| DuckDB (`@duckdb/node-api`) | Analytics, data scripts, Parquet/CSV/JSON, read-only Neon queries | 2.0.1-r.1 | MIT | pending | Adopt | Free, in-process; installs with `--ignore-scripts` (prebuilt binding). Lock down model-written SQL: `SET enable_external_access=false; SET lock_configuration=true` after loading data (verified in pilot). |
| AWS Amplify (Hosting) | Alternative hosting, chosen per project | n/a (service) | n/a | pending | Adopt (conditional) | Basic plan only: $0, pauses at limits, never bills. Gate: AWS signup must not require a card (budget rule); confirm before first use. Vercel stays default. |
| AWS Athena | Serverless SQL over S3 | n/a | n/a | 2026-12-04 | Hold | No free tier (~$5/TB scanned + S3/Glue). DuckDB covers the need locally. |
