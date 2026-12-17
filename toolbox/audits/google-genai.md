# Audit: google-genai

Date: 2026-12-17 · For: Frisco (GH-244 / GH-249) · Audited by Recon (metadata and docs level); **signed off by the Commander 2026-12-17**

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

## Source read (wheel 3.11.1, sha256 00a4c019…efaa4, unzipped, nothing run)
- Endpoints: `generativelanguage.googleapis.com` (Gemini Developer API) and `*-aiplatform.googleapis.com` (Vertex AI). Base URLs can be overridden by GOOGLE_GEMINI_BASE_URL / GOOGLE_VERTEX_BASE_URL (_base_url.py:48-50).
- Keys: GOOGLE_API_KEY, then GEMINI_API_KEY (_api_client.py:175-176).
- **Vertex switch:** when `vertexai` is not passed, GOOGLE_GENAI_USE_ENTERPRISE or GOOGLE_GENAI_USE_VERTEXAI turns it on (_api_client.py:1135-1160); passing project/location without Vertex raises an error. Passing `vertexai=False` explicitly skips the env check.
- "Telemetry" is an `x-goog-api-client` version header on its own requests (_api_client.py:192-209); no separate analytics calls found.
- Deps: anyio, google-auth[requests], httpx2, pydantic, requests, tenacity, websockets, typing-extensions, distro, sniffio. `httpx2` is not yet audited: check it before wiring the scorer (GH-254).
- Rule: `genai.Client(api_key=..., vertexai=False)`; never set GOOGLE_CLOUD_PROJECT or GOOGLE_GENAI_USE_* in Frisco.
