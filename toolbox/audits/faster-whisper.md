# Audit: faster-whisper

Date: 2026-12-17 · For: Frisco (GH-244 / GH-249) · Audited by Recon (metadata and docs level); **signed off by the Commander 2026-12-17**

## Verdict
Adopt, pinned (Commander 2026-12-17: accepted as-is despite no release since 2025-10-31). Re-audit if CTranslate2 or a Whisper alternative moves on.

## Package facts
1.2.1 · MIT · no sdist on PyPI.

## What was checked
- PyPI metadata (version, date, license, dependencies), the project's pyproject/config on GitHub main, and published advisories (OSV or the GitHub Advisory DB): none found at the pinned version.
- **Not checked:** the sdist or wheel at the pinned version (install hooks, network calls at import, secrets handling at source level). Recon's guard blocks downloads, and `pip download` would run build code. Needs the Commander's call on a sandboxed download before these rows count as a full audit.

## Notes and risks
Model weights come from public Hugging Face Hub repos (Systran/*); no token is passed by default (faster_whisper/utils.py), so no HF account is needed. huggingface_hub telemetry is on unless HF_HUB_DISABLE_TELEMETRY=1 (per HF docs; not verified in source). Alternatives to audit if Hold stands: openai-whisper (PyTorch, heavier) or whisper.cpp bindings.

## Usage rules
If adopted: set HF_HUB_DISABLE_TELEMETRY=1 in the transcriber image, download the model at build time, pin the model revision, run with no outbound network at call time.

## Source read (wheel 1.2.1, sha256 79a66ad5…a26a7, unzipped, nothing run)
- Pure-Python wheel; no install hooks (wheels have none). Deps: ctranslate2 >=4,<5 · huggingface-hub >=0.21 · tokenizers · onnxruntime · av · tqdm.
- Only network path: `utils.download_model` calls `huggingface_hub.snapshot_download` (utils.py:116) from the public `Systran/*` repos; a token is sent only if `use_auth_token` is passed (utils.py:113-114). Supports `local_files_only`, `cache_dir` and `revision` (utils.py:52-54).
- The VAD model ships inside the wheel (`assets/silero_vad_v6.onnx`); no download for it.
- No telemetry code in `faster_whisper/`; huggingface_hub's own telemetry is turned off with HF_HUB_DISABLE_TELEMETRY=1.
- Rule: download the model with a pinned `revision` at image build, then run with `local_files_only=True` and HF_HUB_OFFLINE=1.
