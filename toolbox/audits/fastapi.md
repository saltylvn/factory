# Audit: FastAPI

Date: 2026-12-17 · For: Frisco (GH-244 / GH-249) · Audited by Recon (metadata and docs level); **signed off by the Commander 2026-12-17**

## Verdict
Adopt.

## Package facts
0.167.0 · MIT · pdm-backend · 7 core deps (starlette, anyio, pydantic, typing-extensions, typing-inspection, annotated-doc, opentelemetry-api). 0.168.1 is 3 days old.

## What was checked
- PyPI metadata (version, date, license, dependencies), the project's pyproject/config on GitHub main, and published advisories (OSV or the GitHub Advisory DB): none found at the pinned version.
- **Not checked:** the sdist or wheel at the pinned version (install hooks, network calls at import, secrets handling at source level). Recon's guard blocks downloads, and `pip download` would run build code. Needs the Commander's call on a sandboxed download before these rows count as a full audit.

## Notes and risks
opentelemetry-api is an API only (no exporter) unless one is added.

## Usage rules
Pin exact. No business logic in route handlers (thin entry points).
