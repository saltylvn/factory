# Audit: pika

Date: 2026-12-17 · For: Frisco (GH-244 / GH-249) · Audited by Recon (metadata and docs level); **signed off by the Commander 2026-12-17**

## Verdict
Adopt.

## Package facts
1.5.2 (2026-12-15) · BSD-3-Clause · zero runtime deps · setuptools, no build hooks in pyproject.

## What was checked
- PyPI metadata (version, date, license, dependencies), the project's pyproject/config on GitHub main, and published advisories (OSV or the GitHub Advisory DB): none found at the pinned version.
- **Not checked:** the sdist or wheel at the pinned version (install hooks, network calls at import, secrets handling at source level). Recon's guard blocks downloads, and `pip download` would run build code. Needs the Commander's call on a sandboxed download before these rows count as a full audit.

## Notes and risks
Synchronous client (BlockingConnection): consumers are one process per Job, which fits KEDA ScaledJob.

## Usage rules
Ack only after commit; set prefetch 1; credentials from env.
