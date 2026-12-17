# Audit: google-genai

Date: 2026-12-17 · For: Frisco (GH-244 / GH-249) · Audited by Recon (metadata and docs level); **awaiting Commander sign-off**

## Verdict
Pilot: high churn (12 releases since 2026-11-12; first v3 line).

## Package facts
3.11.1 (2026-12-16) · Apache-2.0.

## What was checked
- PyPI metadata (version, date, license, dependencies), the project's pyproject/config on GitHub main, and published advisories (OSV or the GitHub Advisory DB): none found at the pinned version.
- **Not checked:** the sdist or wheel at the pinned version (install hooks, network calls at import, secrets handling at source level). Recon's guard blocks downloads, and `pip download` would run build code. Needs the Commander's call on a sandboxed download before these rows count as a full audit.

## Notes and risks
Defaults to the free Gemini Developer API. It switches to **Vertex AI (paid)** if GOOGLE_GENAI_USE_VERTEXAI=true or a project/location is set (_api_client.py around lines 1133-1160). Reads GOOGLE_API_KEY (takes precedence) or GEMINI_API_KEY. The base URL was not found in that file.

## Usage rules
Construct the client with vertexai=False explicitly; behind Frisco's one model interface; mock in tests; key only in the scorer; daily call and token cap.
