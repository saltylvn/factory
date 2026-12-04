---
name: audit-oss
description: Use when about to adopt, install, or wire in an open-source library, SDK, MCP server, Claude skill, plugin, or reference repo that is not yet in ~/Builder/toolbox/registry.md, or when a pinned tool needs re-auditing after a major version.
---

# Audit open source before adopting

Nothing enters a project until it has an audit file and a registry row.

## Steps
1. **Registry first** — check `~/Builder/toolbox/registry.md`. Row exists with a pinned version → use that version; stop.
2. **Isolate** — work in a new empty folder under the scratchpad / a temp dir. `npm pack <pkg>` or `git clone --depth 1`; never install into a project. If a dependency tree is needed: `npm install --ignore-scripts`.
3. **Read before running** — `package.json` scripts (pre/postinstall), `SKILL.md`, entry points. Run nothing until read.
4. **Check** each and cite file paths:
   - License (permissive? matches use)
   - Network calls at import/run time, telemetry, phone-home URLs
   - Secrets: which env vars, where they're sent, anything logged
   - Defaults that cost money (paid model/provider, cloud resources)
   - Dependency count and weight
   - Maintenance: last release, commit cadence, open issues, tests and CI
   - Fit with `~/Builder/playbook/stack/default-stack.md`
5. **Write** `~/Builder/toolbox/audits/<tool>.md`: Verdict (Adopt / Pilot / Hold / Reject + why) · Package facts (version to pin) · Install scripts · Network/telemetry · Secrets · Cost risk · Stack fit · Maintenance · Risks · Usage rules · Date.
6. **Registry row** — tool, use for, pinned version, license, audit date, verdict, notes.
7. **Wire in small** — pinned exact version, behind an adapter, its own commit, integration test with external calls mocked. New dependency → ask the user first.

## Red flags → Hold or Reject
Install scripts that download or execute; obfuscated code; undisclosed telemetry; no release in 12 months; default to a paid service with no way to override; license incompatible with the project.
