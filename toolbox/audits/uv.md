# Audit: uv

Date: 2026-12-17 · For: Frisco (GH-244 / GH-249) · Audited by Recon (metadata and docs level); **signed off by the Commander 2026-12-17**

## Verdict
Pilot: widely used, but its source is a Rust binary that was not read at all.

## Package facts
0.13.14 · MIT OR Apache-2.0 · binary wheels (maturin), no Python deps. 0.13.17 is one day old: keep a 7-day cooldown before pinning newer.

## What was checked
- PyPI metadata (version, date, license, dependencies), the project's pyproject/config on GitHub main, and published advisories (OSV or the GitHub Advisory DB): none found at the pinned version.
- **Not checked:** the sdist or wheel at the pinned version (install hooks, network calls at import, secrets handling at source level). Recon's guard blocks downloads, and `pip download` would run build code. Needs the Commander's call on a sandboxed download before these rows count as a full audit.

## Notes and risks
No telemetry in config; docs list only index and proxy env vars (UV_INDEX, UV_PROXY_INDEX, HTTP(S)_PROXY). Runtime network beyond the package index not verified.

## Usage rules
Pin the uv version in CI and the README. Commit `uv.lock`. No private indexes.
