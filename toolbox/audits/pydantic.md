# Audit: Pydantic

Date: 2026-12-17 · For: Frisco (GH-244 / GH-249) · Audited by Recon (metadata and docs level); **signed off by the Commander 2026-12-17**

## Verdict
Adopt.

## Package facts
2.14.4 (2026-11-19) · MIT · hatchling · pydantic-core pinned exactly (compiled) · 4 core deps.

## What was checked
- PyPI metadata (version, date, license, dependencies), the project's pyproject/config on GitHub main, and published advisories (OSV or the GitHub Advisory DB): none found at the pinned version.
- **Not checked:** the sdist or wheel at the pinned version (install hooks, network calls at import, secrets handling at source level). Recon's guard blocks downloads, and `pip download` would run build code. Needs the Commander's call on a sandboxed download before these rows count as a full audit.

## Notes and risks
None found.

## Usage rules
Validate every external input and every model output with a schema.
