# Audit: faster-whisper's transitive packages

Date: 2026-12-22 · For: Frisco transcriber image (GH-253), under faster-whisper 1.2.1 (`audits/faster-whisper.md`) · Audited from the wheels (unzipped, nothing installed or run); approved by the Commander 2026-12-22

Versions come from `uv.lock` in the GH-253 worktree. Every wheel's sha256 was checked against that lock. The macOS arm64 wheels were read; the image installs the manylinux x86_64 wheels of the same versions, and their binaries were not read.

## Verdicts
| Package | Pinned | License | Released | Verdict |
|---|---|---|---|---|
| ctranslate2 | 4.9.4 | MIT | 2026-12-18 | Adopt (cooldown ends 2026-12-25) |
| av (PyAV) | 19.1.0 | BSD-3-Clause; bundles FFmpeg (LGPL-3.0+) **and libx264/libx265 (GPL-2.0+)** | 2026-12-12 | **Pilot**: file decode is broken, so only the WAV path may be used |
| onnxruntime | 1.32.0 | MIT | 2026-11-13 | Adopt |
| huggingface-hub | 2.8.0 | Apache-2.0 | 2026-12-17 | Adopt with env rules (cooldown ends 2026-12-24) |
| hf-xet | 1.8.2 | Apache-2.0 | 2026-12-08 | Adopt (build time only) |
| numpy | 2.5.5 | BSD-3-Clause AND 0BSD AND MIT AND Zlib AND CC0-1.0 | 2026-11-15 | Adopt |
| tokenizers | 0.23.3 | Apache-2.0 | (0.23 line; faster-whisper caps `<1`) | Adopt |
| Minor: tqdm 4.70.2 (MPL-2.0 AND MIT), fsspec 2026.9.0 (BSD-3), filelock 4.7.0 (MIT), flatbuffers 26.12.11 (Apache-2.0), protobuf 7.37.1 (BSD-3), plus pyyaml, packaging, click | as locked | permissive (MPL-2.0 is fine unmodified) | | Adopt |

Advisories: none in OSV for any of these versions (checked 2026-12-22).

## Install scripts
All of them are wheels, so none runs install code, and no `.pth` files were found. Entry points only run when called: `ct2-*-converter` (ctranslate2), `pyav`, `onnxruntime_test`, `f2py` / `numpy-config`, `tqdm`, and `hf` / `tiny-agents` (huggingface-hub).
- huggingface-hub also registers a **pytest plugin** (`pytest11` → `huggingface_hub/_pytest_plugin.py`). It loads in any pytest run where the package is installed. It only redacts HF tokens from failure reports (it reads `HF_TOKEN`); it is benign. Turn it off with `-p no:huggingface_hub`.

## Network and telemetry
- **huggingface-hub** is the only package that talks to the network on its own. Nothing runs at import: `__init__.py` lazy-loads.
  - `snapshot_download` fetches the model from `https://huggingface.co` (`HF_ENDPOINT` overrides it; `constants.py:68-70`). With hf-xet installed, files come through Xet CAS (`cas.xethub.hf.co`); `HF_HUB_DISABLE_XET=1` switches to plain HTTP.
  - Telemetry: `send_telemetry` posts to `{ENDPOINT}/api/telemetry/...` (`utils/_telemetry.py:114`). faster-whisper never calls it. It is gated by `HF_HUB_DISABLE_TELEMETRY`, `DO_NOT_TRACK` or offline mode (`constants.py:246-249`, `_telemetry.py:66`).
  - **Agent detection (new in the 2.x line):** while telemetry is on, every request's User-Agent is tagged with the AI agent harness it detects from env vars, e.g. Claude Code (`utils/_headers.py:183-188`). To do that it fetches `{ENDPOINT}/api/agent-harnesses` once a day and caches the list in `$HF_HOME/.agent_harnesses.json` (`utils/_detect_agent.py:143-204`). `HF_HUB_DISABLE_TELEMETRY=1` removes the tag; `HF_HUB_OFFLINE=1` stops the fetch (`_detect_agent.py:191`).
  - The CLI update check runs only in the `hf` CLI (`cli/_cli_utils.py:1155`); `HF_HUB_DISABLE_UPDATE_CHECK=1` turns it off.
- **hf-xet** (Rust binary) has its own telemetry setting: the binary holds `HF_XET_TELEMETRY_ENABLED`. huggingface-hub switches it off when telemetry is disabled or offline mode is on (`utils/_xet.py:319-320`).
- **av:** `av/datasets.py` calls `urlopen` only for PyAV's test data, when called explicitly. **numpy:** `lib/_datasource.py` opens URLs only when given a URL. **onnxruntime:** `transformers/convert_tf_models_to_pytorch.py` uses `requests.get` (a conversion tool, never imported here). The `enable_telemetry_events` / `disable_telemetry_events` exports (`onnxruntime/__init__.py:54-55`) are not called by faster-whisper, and no telemetry URL appears in the macOS binary.
- **fsspec:** the github/gist filesystems use the network only when those protocols are used. **ctranslate2, tokenizers, tqdm, filelock, flatbuffers, protobuf:** no network code found in the Python sources.

## Secrets
- huggingface-hub finds a token on its own (`utils/_auth.py:60-160`): OIDC exchange (`HF_OIDC_*`), then `HF_TOKEN` / `HUGGING_FACE_HUB_TOKEN`, then the token file `$HF_HOME/token`, then Colab secrets. If one exists, `snapshot_download(token=None)` **sends it even for public repos**. `HF_HUB_DISABLE_IMPLICIT_TOKEN=1` or `token=False` stops that.
- No other package reads credentials.

## Cost risk
None by default. huggingface-hub can reach paid HF services (Inference Providers, Inference Endpoints, Jobs, through `InferenceClient`, the `hf` CLI and `tiny-agents`), but only with explicit calls and a token. Frisco uses none of them. Nothing defaults to a paid service.

## Weight (manylinux x86_64 wheels, from the lock)
av 29.6 MB · ctranslate2 28.8 MB · onnxruntime 27.8 MB · numpy 15.7 MB · hf-xet 4.4 MB · tokenizers 3.4 MB. About 110 MB of wheels, before the model. This is why Whisper stays out of the slim image.

## Maintenance
All are active. Many releases are very recent: ctranslate2 4.9.4 (4 days old on the audit date), huggingface-hub 2.8.0 (5 days), filelock 4.7.0 and protobuf 7.37.1 (4 days). That is inside the 7-day cooldown (`audits/uv.md`). tokenizers 1.0.0 is out, but faster-whisper caps `tokenizers<1`. av keeps an 18.x branch (18.1.1, 2026-11-21). faster-whisper itself has not released since 2025-10-31, so its deps drift ahead of it.

## Risks
1. **av 19.x breaks faster-whisper's file decode.** faster-whisper calls `av.open(..., metadata_errors="ignore")` (`faster_whisper/audio.py:46`); `open()` in av 19.1.0 has no `metadata_errors` argument (`av/container/core.pyi:141-151`; av 18.1.1 has it, `core.pyi:118`). Passing a file path or a file object to `transcribe()` fails. Frisco's adapter avoids this: it decodes WAV itself and passes a float32 array (`src/frisco/adapters/whisper.py:18-27`). `import av` still happens when faster_whisper is imported.
2. **GPL binaries in av.** The wheel bundles `libx264` and `libx265` (GPL-2.0+) next to FFmpeg, which reports "LGPL version 3 or later" with `--enable-libx264 --enable-libx265 --enable-version3`. Private use and internal images are fine. **Publishing the transcriber image** (a public registry, or a client's environment) is distribution and brings GPL source obligations. av 18.1.1 bundles the same libraries.
3. **faster-whisper and huggingface-hub 2.x:** `download_model(output_dir=...)` passes `local_dir_use_symlinks`, which `snapshot_download` in 2.8.0 no longer accepts (`_snapshot_download.py:49-70`), so it would raise TypeError. Frisco passes a local `model_dir` and uses its own `scripts/fetch_model.py`, so this path is not used.
4. Agent tagging and the implicit token mean that running `fetch_model.py` by hand from a Claude Code shell, without the env vars below, tags the request and can send a personal HF token.

## Usage rules
- Set these env vars in the transcriber image, both stages (the build stage has `HF_HUB_DISABLE_TELEMETRY=1` already): `HF_HUB_DISABLE_TELEMETRY=1`, `HF_HUB_DISABLE_IMPLICIT_TOKEN=1`, `HF_HUB_DISABLE_UPDATE_CHECK=1`, `HF_XET_TELEMETRY_ENABLED=0`. Add `HF_HUB_OFFLINE=1` at run time (already set). Use the same env vars when you run `fetch_model.py` by hand.
- Never pass audio files or paths to faster-whisper while av is 19.x. Decode to float32 in Frisco (already done). The other option is to pin `av==18.1.1` in the `whisper` group. That is one line, but it holds a dependency back; only do it if file decode is ever needed.
- Do not publish the transcriber image without a GPL review. Keep it private.
- Keep the cooldown: do not ship ctranslate2 4.9.4 or huggingface-hub 2.8.0 before 2026-12-25 / 2026-12-24, or lock the previous releases instead.
- Re-audit when faster-whisper releases, or on any major bump of av, huggingface-hub or ctranslate2.
