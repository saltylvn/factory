# Audit: testcontainers (Python)

Date: 2026-12-17 · For: Frisco (GH-244 / GH-249) · Audited by Recon (metadata and docs level); **signed off by the Commander 2026-12-17**

## Verdict
Adopt (dev and CI only).

## Package facts
4.15.0 (2026-07-24) · Apache-2.0 · 52 requires entries including extras.

## What was checked
- PyPI metadata (version, date, license, dependencies), the project's pyproject/config on GitHub main, and published advisories (OSV or the GitHub Advisory DB): none found at the pinned version.
- **Not checked:** the sdist or wheel at the pinned version (install hooks, network calls at import, secrets handling at source level). Recon's guard blocks downloads, and `pip download` would run build code. Needs the Commander's call on a sandboxed download before these rows count as a full audit.

## Notes and risks
Starts a Ryuk reaper container (testcontainers/ryuk:0.8.1, per docs; not read in source) that needs the Docker socket. TESTCONTAINERS_RYUK_DISABLED=true turns it off (not recommended).

## Usage rules
Tests only; install only the postgres and rabbitmq extras.
