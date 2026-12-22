# Audit: httpx2 (with httpcore2 and truststore)

Date: 2026-12-22 · For: Frisco scorer (GH-254, via google-genai 3.11.1) and the transcriber (via huggingface-hub 2.8.0) · Audited from the wheels (unzipped, nothing installed or run); approved by the Commander 2026-12-22

## Verdict
Adopt, transitive only (never a direct Frisco import). Clean source: no telemetry, no install hooks, no outbound calls of its own. Watch the churn: the project is seven months old with 29 releases.

## Package facts
- httpx2 **2.18.1** (2026-12-07, latest) · BSD-3-Clause · pure-Python wheel, sha256 72412b3d…78372 (matches Frisco's `uv.lock`).
- Why this version: google-genai 3.11.1 requires `httpx2>=2.0.0,<3.0.0` and huggingface-hub 2.8.0 requires `httpx2>=2.0.0,<3`; both resolve to 2.18.1.
- httpx2 pins `httpcore2==2.18.1` (BSD-3-Clause, sha256 7efa2a2b…) and pulls `truststore` 0.10.5 (MIT, 2026-10-12, sha256 9aaaedae…), anyio, idna, typing-extensions. `httpx2-jsfetch` is Emscripten-only and never installs here.
- Maintainer: the `pydantic` GitHub org (github.com/pydantic/httpx2), a fork of HTTPX. First release 2026-05-11.
- Advisories: none in OSV for httpx2, httpcore2 or truststore at these versions (checked 2026-12-22).

## Install scripts
None. Wheels run no install code; no `.pth` files. One console script, `httpx2` (`httpx2._main:main`), only when called.

## Network and telemetry
- No analytics, update checks or hard-coded hosts: the only URLs in the source are docstring examples (`_urls.py`, `_decoders.py`).
- It connects only where the caller points it.
- With `trust_env=True` (the default) it reads proxy env vars (`HTTP(S)_PROXY`, `ALL_PROXY`, `NO_PROXY`, via `get_environment_proxies`, `_client.py:225-228`) and `SSL_CERT_FILE` / `SSL_CERT_DIR` (httpcore2 `_ssl.py:22-24`).
- TLS verification uses the OS trust store through truststore (httpcore2 `_ssl.py:7,27`), not certifi. truststore calls the macOS Security framework through ctypes (`truststore/_macos.py`); that is expected, nothing is obfuscated.

## Secrets
It reads no keys of its own. Auth headers come from the caller (google-genai sends the Gemini key; huggingface-hub sends an HF token if one is set). It logs no request bodies.

## Cost risk
None. It is a plain HTTP client.

## Stack fit
Fits: it is the shared HTTP client under both Frisco integrations. Keep it out of `pyproject.toml` and let the lock pin it.

## Maintenance
Active: 29 releases since 2026-05-11, the last on 2026-12-07; a large org maintains it. It is young, so expect breaking minors while it settles.

## Risks
- High churn on a young fork. A minor bump can change behaviour under both google-genai and huggingface-hub at once.
- Env proxies apply silently. A stray `HTTPS_PROXY` in an image would route Gemini traffic through it.

## Usage rules
- Transitive only; the lock pins it. Re-audit on a 3.x major or when the lock moves it off 2.18.x.
- Keep the 7-day cooldown before taking a newer release.
- Set no proxy env vars in Frisco images.
