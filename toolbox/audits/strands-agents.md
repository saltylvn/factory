# Audit: Strands Agents TypeScript SDK (`@strands-agents/sdk`)

## Summary verdict
**Pilot.** Clean package (no install scripts, no telemetry by default, Apache-2.0, very active), but it defaults to paid Bedrock, has unbounded loop limits and heavy retries by default, and its `VercelModel` does not accept the current AI SDK v7 Google provider.

## Package facts
- Version to pin: **`1.28.0`** exact (published 2026-12-03; `latest`). npm provenance attestation (SLSA v1) present.
- Integrity: `sha512-wNjOFpFcQnYZFEYShsddvhJ0WsxDpaQeKo1Wpohp1KibfVuqTLliaBk4I3KLtopgx8SdqEUjj1s/WVmibJ7/Wg==`
- License: Apache-2.0 (`LICENSE`). Transitive licenses: 31 Apache-2.0, 12 MIT, 3 ISC, 1 0BSD.
- Engines: `node >=22.0.0` (Vercel Node 22+ runtime is fine; Edge runtime is not the target).
- Tarball: 1,265 files, 5.7 MB unpacked (ships `dist/` + `.d.ts` + source maps).
- Runtime deps: 9 direct (`@aws-sdk/client-bedrock-runtime`, `@aws-sdk/credential-provider-node`, `@smithy/*` x3, `@modelcontextprotocol/ext-tasks`, `uuid`, `yaml`, `@types/json-schema`).
- Required peers auto-installed by npm: `zod ^4.5.4`, `@opentelemetry/api`, `@modelcontextprotocol/client ^2`. 26 optional peers (OpenAI, Anthropic, `@google/genai`, `@ai-sdk/provider`, OTEL exporters, S3, Cedar, etc.).
- Full install (`--ignore-scripts`): 47 packages, 46 MB `node_modules` (AWS SDK + Smithy ~14 MB, pulled in even if Bedrock is unused).
- Repo: `strands-agents/harness-sdk` monorepo, TS SDK in `strands-ts/`.

## Install scripts
- No `preinstall` / `install` / `postinstall` in the package (`package.json` scripts).
- `prepare` / `prebuild` copy `../shared/model-info.json`; `prepare` only runs for local/git installs, not registry installs. `prepack` = build (publisher side).
- No transitive package in the installed tree declares install scripts (`npm query` check).

## Network / telemetry findings
- No network calls at import time. Root import (`dist/src/index.node.js` -> `register-node-defaults.js`) only registers a host sandbox and an MCP config loader.
- Telemetry is opt-in: OTLP exporters are created only when you call `setupTracer/setupMeter({ exporters: { otlp: true } })` (`dist/src/telemetry/config.js:122,175`). Otherwise spans go to the no-op global `@opentelemetry/api`.
- Third-party endpoints exist but only when you instantiate them: `DecisionsAPIDecisionModel` -> `https://decisionapi.net/v1/systemone` (`dist/src/decisions/decisions-api-decision-model.js:4`), `TypeSafeDecisionModel` -> `https://api.typesafe.ai/v1/systemone` (`dist/src/decisions/typesafe-decision-model.js:4`). Exported from the root index; never construct them.
- `fetch` call sites are limited to opt-in tools/plugins: `vended-tools/http-request`, `vended-tools/web-fetch`, `vended-plugins/skills/skill.js` (remote SKILL.md), decisions HTTP adapter.
- No analytics or phone-home URLs found (all other URLs are docs/examples).

## Secrets / credential handling
- Env vars read: `GEMINI_API_KEY` (`dist/src/models/google/model.js:258`), `OPENAI_API_KEY`, `ANTHROPIC_API_KEY`, `AWS_REGION`/`AWS_DEFAULT_REGION`, `OTEL_*` naming vars; `JEV_API_KEY`, `TYPESAFE_API_KEY` (decision models only).
- Bedrock uses the AWS default credential chain (`@aws-sdk/credential-provider-node`): env, `~/.aws`, SSO, IMDS. On Vercel with no AWS creds this fails rather than billing.
- MCP config loader interpolates `${VAR}` / `${env:VAR}` from `process.env` into server config (`dist/src/mcp/config.node.js:151`) and can read a config file from `~/` paths you pass. Only pass explicit configs.
- Default `printer: true` streams model output to stdout (`dist/src/agent/agent.d.ts:129`): set `printer: false` so PII/model output is not dumped to Vercel logs.

## Default model & cost risk
- **No model configured -> `new BedrockModel()`** with `global.anthropic.claude-sonnet-4-6` in `us-west-2` (`dist/src/agent/agent.js:274`, `dist/src/models/defaults.js`). A string `model` is also treated as a Bedrock model ID (`agent.js:267`), as is a string `auxModel` (`agent.js:95`). Paid AWS.
- Gemini default if you use `GoogleModel` without `modelId`: `gemini-3.8-flash` (logs a "subject to change" warning). Always pass `modelId`.
- `InvokeLimits` (`turns`, `outputTokens`, `totalTokens`, `structuredOutputAttempts`) default to **unbounded** (`dist/src/types/agent.d.ts:146`).
- `DefaultModelRetryStrategy`: 6 attempts, 4 s base, up to 240 s backoff (`dist/src/retry/default-model-retry-strategy.js:12-14`): burns free-tier quota on 429s and can exceed a Vercel function timeout.

## Fit with my stack
- **Gemini, native (recommended):** `import { GoogleModel } from '@strands-agents/sdk/models/google'` (export `./models/google` -> `dist/src/models/google/index.js`); needs optional peer `@google/genai ^2.6.0`. Reads `GEMINI_API_KEY`.
- **Gemini via VercelModel:** `import { VercelModel } from '@strands-agents/sdk/models/vercel'` (export `./models/vercel` -> `dist/src/models/vercel.js`), `new VercelModel({ provider: google('<model>') })`. It is typed against **`LanguageModelV3` / `@ai-sdk/provider ^3`** (`dist/src/models/vercel.d.ts`). Current `@ai-sdk/google@4.0.132` (AI SDK `ai@7.1.0`) ships `specificationVersion = "v4"` (verified in its dist), so it will not type-check. Only `@ai-sdk/google@3.x` (latest 3.0.152, provider 3.0.19) fits. No runtime spec-version check found in `vercel.js`, so a mismatch would fail late.
- **Inside an Inngest step:** works as a library call (`await agent.invoke(...)`). Set `limits`, `retryStrategy` with `maxAttempts: 1` (let Inngest own retries), `printer: false`.
- **Checkpointing:** `checkpointing: true` (marked `@experimental`) pauses at `afterModel`/`afterTools`, returns `stopReason: 'checkpoint'`; resume with `{ checkpointResume: { checkpoint } }` (`dist/src/agent/agent.d.ts:217-228`). Checkpoint excludes conversation state, so pair with a `SessionManager`; built-in storage is file or S3 only (`dist/src/session/`), so Neon needs a custom storage adapter. This maps to "one Inngest step per cycle".
- **Hooks:** `BeforeInvocation/AfterInvocation`, `Before/AfterModelCall`, `Before/AfterToolCall`, `Before/AfterTools`, `MessageAdded`, `Interrupt`, `AgentResult` (`dist/src/hooks/events.js`): good for audit logging and cost caps.
- **MCP:** `McpClient` exported from root (`dist/src/mcp/client.js`, uses `@modelcontextprotocol/client` v2).
- **Overlap:** Vercel AI SDK already gives a tool loop (`stopWhen`) with Gemini. Strands adds hooks, checkpointing, limits, multi-agent; justify before adding a second agent framework.
- Default sandbox is host execution (`NotASandboxLocalEnvironment`, `dist/src/sandbox/register-node-defaults.js`); it vends no tools by default, but shell/bash/python-repl vended tools would run on the host.

## Maintenance signals (checked 2026-12-04)
- 9,397 stars, 1,614 forks, not archived; last push 2026-12-04; last `strands-ts` commit 2026-12-04.
- Releases: weekly cadence (1.21.0 on 2026-10-14 to 1.28.0 on 2026-12-03); 57 versions since 2025-11-28; 1.0.0 on 2026-04-30.
- 802 open issues repo-wide (monorepo: Python, TS, Rust, CLI); 204 labeled `typescript`.
- CI: `typescript-pr-and-push`, `typescript-ts-test`, `typescript-integration-test`, `typescript-security-audit`, `typescript-test-package-pack` workflows; `strands-ts/test/{integ,packages}` plus vitest unit/browser/type suites.
- Maintainers: AWS-affiliated (`strands-agents@amazon.com` + 5 individuals).

## Risks
- Silent paid default (Bedrock) if `model` is omitted or passed as a string.
- Unbounded loops and long retry backoff by default.
- AI SDK version skew: VercelModel pinned to provider v3 while ecosystem is on v4.
- Fast-moving API (weekly minors, many `@experimental` features incl. checkpointing); breaking churn likely.
- 46 MB install, AWS SDK always pulled in; check Vercel function bundle size.
- Opt-in third-party decision endpoints exported from root index.

## Recommended pin + usage rules
- `"@strands-agents/sdk": "1.28.0"` exact; plus `"@google/genai"` pinned (check current 2.x) for `GoogleModel`. If using VercelModel, pin `@ai-sdk/google@3.0.152` in an isolated adapter only.
- Always pass an explicit model object with explicit `modelId`; never a string. Add a test asserting `agent.model` is not `BedrockModel`.
- Always set `limits: { turns, totalTokens }`, `retryStrategy: new DefaultModelRetryStrategy({ maxAttempts: 1 })`, `printer: false`.
- Never construct `DecisionsAPIDecisionModel`, `TypeSafeDecisionModel`, or host-exec vended tools (bash/shell/python-repl).
- Wrap behind the one AI/agent adapter; use hooks for audit logs and per-run cost caps. Treat `checkpointing` as experimental; spike it in one Inngest workflow before relying on it.

## Date audited
2026-12-04 (`@strands-agents/sdk@1.28.0`, inspected from `npm pack` tarball; no code executed).
