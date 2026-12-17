# Audit: pytest

Date: 2026-12-17 · For: Frisco (GH-244 / GH-249) · Audited by Recon (metadata and docs level); **signed off by the Commander 2026-12-17**

## Verdict
Adopt (dev only).

## Package facts
9.1.1 · MIT · setuptools + setuptools-scm · 7 core deps. 9.2.0 exists, but pytest-xdist does not yet support it (FastAPI caps pytest<9.2).

## What was checked
- PyPI metadata (version, date, license, dependencies), the project's pyproject/config on GitHub main, and published advisories (OSV or the GitHub Advisory DB): none found at the pinned version.
- **Not checked:** the sdist or wheel at the pinned version (install hooks, network calls at import, secrets handling at source level). Recon's guard blocks downloads, and `pip download` would run build code. Needs the Commander's call on a sandboxed download before these rows count as a full audit.

## Notes and risks
Dev and CI only.

## Usage rules
Pin exact; no pytest-xdist until 9.2 support lands.
