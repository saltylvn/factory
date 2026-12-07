# Toolbox registry
Audit before adopting (skill: `audit-oss`). Pin exact versions. Verdicts: Adopt · Pilot · Hold · Reject.

| Tool | Use for | Version pinned | License | Audit date | Verdict | Notes |
|---|---|---|---|---|---|---|
| Strands Agents (`@strands-agents/sdk`, `strands-evals`) | Worker agent loop, multi-agent patterns, offline evals | 1.28.0 (+ `@google/genai` 2.32.0; peer is ^2.6, not 3.x) | Apache-2.0 | 2026-12-04 | Adopt via pilot | Rules: explicit `GoogleModel` object (string/omitted model = paid Bedrock); `limits` on every invoke; `DefaultModelRetryStrategy({ maxAttempts: 1 })`; `printer: false`; never construct decision models or host-exec tools; `VercelModel` needs AI SDK provider v3, not v4. Checkpointing is experimental. Pilot: `projects/_sandbox/strands-pilot`. Audit: `audits/strands-agents.md`. |
| DuckDB (`@duckdb/node-api`) | Analytics, data scripts, Parquet/CSV/JSON, read-only Neon queries | 2.0.1-r.1 | MIT | pending | Adopt | Free, in-process; installs with `--ignore-scripts` (prebuilt binding). Lock down model-written SQL: `SET enable_external_access=false; SET lock_configuration=true` after loading data (verified in pilot). |
| MCP Python SDK (`mcp`) | Scope MCP server (design §11): stateless Streamable HTTP | 2.3.0 (`==2.3.0`; already in Scope's `uv.lock` via Strands) | MIT | 2026-12-07 | Adopt (Scope) | API: `MCPServer(...).streamable_http_app(stateless_http=True, json_response=True)` (verified in installed source). Latest protocol `2026-07-28`. Audit was grep-level only: no telemetry or outbound calls found; OpenTelemetry API only (no exporter). Full audit before a major bump. MCP Inspector (npm 2.18.0, `npx`) is dev-only, not yet audited, needs Node ≥26.12.1. Research: Linear SLTY-40. |
| pnpm | Package manager for Scope's TypeScript workspace | 10.28.0 (global, `npm install -g pnpm@10.28.0`; matches Scope's `packageManager`) | MIT | pending | Adopt (Scope) | Node 26 ships without corepack, so install directly. Use `--frozen-lockfile` locally and in CI. Verified `make install && make check` on Scope main 2026-12-07 (SLTY-38). Full audit pending. |
| Playwright (`@playwright/test`) | Breacher UI smoke tests (Chromium headless shell only), pilot in War Room | 1.65.2 (exact, no caret; brings `playwright` and `playwright-core` 1.65.2; align atlas-flow's `playwright-core` 1.64.1 on its next bump) | Apache-2.0 | 2026-12-07 | Adopt (pilot in War Room) | Grep audit of the 1.65.2 tarballs: no install scripts, no telemetry or analytics (the only hit is a Firefox pref that turns telemetry *off*), outbound calls only to download browsers from `cdn.playwright.dev` and `playwright.download.prss.microsoft.com`. Install deps with `--ignore-scripts`, then `npx playwright install chromium --only-shell` (~200 MB). `webServer` runs `npm run start` after `build`; e2e specs use `*.spec.ts` so they stay out of Vitest. CI cost (estimate): about +1.5 min per run, about +40 to +60 min/month per repo, 2–3% of the Free 2,000 min. Research: OPS-50; adoption: OPS-54. |
| AWS Amplify (Hosting) | Alternative hosting, chosen per project | n/a (service) | n/a | pending | Adopt (conditional) | Basic plan only: $0, pauses at limits, never bills. Gate: AWS signup must not require a card (budget rule); confirm before first use. Vercel stays default. |
| AWS Athena | Serverless SQL over S3 | n/a | n/a | 2026-12-04 | Hold | No free tier (~$5/TB scanned + S3/Glue). DuckDB covers the need locally. |

## Model providers (free tiers, checked 2026-12-04)
Wire through `createAgent()` config only. **No client, personal, or health data on any free tier.**

| Provider | Role | Free limits (example) | Data use | Verdict | Notes |
|---|---|---|---|---|---|
| Google Gemini API | Primary | Varies by model | **Free tier trains on prompts; humans may review** | Adopt | Strands `GoogleModel` + `@google/genai` 2.32.0. Always set `modelId`. |
| Groq | Fallback | gpt-oss-120b: 30 RPM, 1K RPD, 200K TPD | Not retained by default (logs ≤30 days) | Adopt | Strands `OpenAIModel` (`api: 'chat'`, baseURL `https://api.groq.com/openai/v1`) + `openai` 6.49.0 (peer ^6.45, not 7.x). Unsupported fields: `logprobs`, `logit_bias`, `messages[].name`. Chained via `ModelRouter` (`maxSwitches: 1`). Untested live. |
| Cloudflare Workers AI | Third option | 10,000 neurons/day | Not stated | Hold | Llama, Gemma 4, Qwen3, gpt-oss. Some models need billing. |
| OpenRouter `:free` | Experiments | 20 RPM, 50 RPD | Per model | Hold | 1,000 RPD only after buying credits. |
| AWS Bedrock | Client work on AWS | No free tier | Not stated | Hold | Many open models; per-token pricing only. |
| Cerebras | — | $5 trial credits | Not stated | Reject | Requires a card. |
| Mistral La Plateforme | — | No free API | — | Reject | Free mode has no API access. |
| GitHub Models | — | — | — | Reject | Retired 2026-07-30. |
| Ollama (local) | Private/offline later | Hardware-bound | Local | Hold | 8 GB M2 too small; revisit with 32 GB+ machine. |
