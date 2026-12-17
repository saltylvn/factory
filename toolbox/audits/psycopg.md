# Audit: psycopg (v3)

Date: 2026-12-17 · For: Frisco (GH-244 / GH-249) · Audited by Recon (metadata and docs level); **signed off by the Commander 2026-12-17**

## Verdict
Adopt (license to confirm).

## Package facts
3.3.10 (2026-12-08) · **LGPL-3.0-only** · use with the [binary] extra (psycopg-binary 3.3.10) · setuptools, no custom build commands seen in pyproject. setup.py and the binary wheel's contents not checked.

## What was checked
- PyPI metadata (version, date, license, dependencies), the project's pyproject/config on GitHub main, and published advisories (OSV or the GitHub Advisory DB): none found at the pinned version.
- **Not checked:** the sdist or wheel at the pinned version (install hooks, network calls at import, secrets handling at source level). Recon's guard blocks downloads, and `pip download` would run build code. Needs the Commander's call on a sandboxed download before these rows count as a full audit.

## Notes and risks
LGPL is fine for using the library unmodified in an MIT project; don't vendor or modify it. Commander to confirm.

## Usage rules
Pin exact; parameterised queries only; connection string from env, never logged.
