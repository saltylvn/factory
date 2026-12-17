# Audit: faster-whisper

Date: 2026-12-17 · For: Frisco (GH-244 / GH-249) · Audited by Recon (metadata and docs level); **awaiting Commander sign-off**

## Verdict
**Hold:** last release 1.2.1 on 2025-10-31, more than 12 months ago (an audit-oss red flag). The design's transcriber depends on it, so the Commander decides: accept it as-is with a pinned version (CTranslate2's own maintenance not checked), or audit a replacement.

## Package facts
1.2.1 · MIT · no sdist on PyPI.

## What was checked
- PyPI metadata (version, date, license, dependencies), the project's pyproject/config on GitHub main, and published advisories (OSV or the GitHub Advisory DB): none found at the pinned version.
- **Not checked:** the sdist or wheel at the pinned version (install hooks, network calls at import, secrets handling at source level). Recon's guard blocks downloads, and `pip download` would run build code. Needs the Commander's call on a sandboxed download before these rows count as a full audit.

## Notes and risks
Model weights come from public Hugging Face Hub repos (Systran/*); no token is passed by default (faster_whisper/utils.py), so no HF account is needed. huggingface_hub telemetry is on unless HF_HUB_DISABLE_TELEMETRY=1 (per HF docs; not verified in source). Alternatives to audit if Hold stands: openai-whisper (PyTorch, heavier) or whisper.cpp bindings.

## Usage rules
If adopted: set HF_HUB_DISABLE_TELEMETRY=1 in the transcriber image, download the model at build time, pin the model revision, run with no outbound network at call time.
