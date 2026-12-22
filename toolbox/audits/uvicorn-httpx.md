# Audit: uvicorn and httpx (with h11, click, anyio, idna; httpcore, certifi)

Date: 2026-12-22 · For: Frisco intake API (`frisco api`, under fastapi 0.167.0) and its TestClient tests · Audited from the wheels and sdists (downloaded into an empty scratch folder, sha256 checked against PyPI, unzipped and read; nothing installed, imported or run) · Pending the Commander's sign-off

## Verdicts
| Package | Pinned | License | Released | Verdict |
|---|---|---|---|---|
| uvicorn (plain, no extras) | **0.57.0** (latest 0.58.0 is 6 days old; cooldown ends 2026-12-23) | BSD-3-Clause | 2026-12-14 | Adopt |
| httpx | 0.29.0 (latest) | BSD-3-Clause | 2026-11-26 | **Reject for Frisco**: clean source, but not needed (see below) |
| h11 | 0.16.0 (already in Frisco `uv.lock`, via httpcore2) | MIT | 2025-04-24 | Adopt, transitive |
| click | 8.5.1 (already in `uv.lock`, via huggingface-hub) | BSD-3-Clause | 2026-11-06 | Adopt, transitive |
| anyio | 4.16.0 (already in `uv.lock`, via fastapi/starlette/httpx2) | MIT | 2026-11-01 | Adopt, transitive |
| idna | 3.22 (already in `uv.lock`, via anyio/httpx2) | BSD-3-Clause | 2026-12-10 | Adopt, transitive |
| httpcore 1.0.9, certifi 2026.11.20 | only if httpx is added | BSD-3-Clause; MPL-2.0 | 2025-04-24; 2026-11-20 | Not needed (httpx deps); source clean |

- sniffio is not pulled by any of these (httpx 0.29 and anyio 4.16 dropped it); nothing to audit.
- Wheels for anyio, click, h11 and idna match the sha256 in Frisco's `uv.lock` (main, `4e1e22f`).
- Advisories: none in OSV for any version above, nor for starlette 1.10.0 (checked 2026-12-22). h11 0.16.0 is the fix release for CVE-2025-43859.

## Key finding: use httpx2 for TestClient, not httpx
- Starlette (locked at 1.10.0 under fastapi 0.167.0; latest 1.11.2) imports **`httpx2` first** in `starlette/testclient.py:26-44`. It falls back to `httpx` only if httpx2 is missing, and then emits a `StarletteDeprecationWarning` ("Using `httpx` with `starlette.testclient` is deprecated; install `httpx2` instead").
- Starlette's own `full` extra caps `httpx<0.29.0`, so the current httpx 0.29.0 is outside the range Starlette tests against.
- httpx2 2.18.1 is already in Frisco's `uv.lock` (through google-genai) and is audited separately (`audits/httpx2.md`, PR #307).
- So: add **`httpx2==2.18.1`** to the `dev` group explicitly (so tests don't rely on google-genai keeping it), and do not add `httpx`.
- **This narrows #307's httpx2 rule** ("Adopt, transitive only (never a direct Frisco import)", "Keep it out of pyproject.toml"): httpx2 may now be a direct **dev/test** dependency, only so Starlette's TestClient has it. Frisco's runtime code still never imports httpx2, and it stays out of the runtime `dependencies`. Adding httpx would bring httpcore + certifi for nothing, and Starlette would ignore it anyway.

## Extras: plain `uvicorn`, not `uvicorn[standard]`
- `[standard]` adds uvloop, httptools (C), watchfiles (Rust), websockets, python-dotenv and pyyaml: six more packages to audit and two native binaries in the slim image.
- Frisco's intake API is low-volume JSON and uses no websockets; plain uvicorn runs h11 (pure Python) on asyncio. Reload in dev falls back to stat polling without watchfiles.
- Do not use `fastapi[standard]` either: it pulls `uvicorn[standard]` and the FastAPI Cloud CLI.

## Install scripts
- None in the wheels; no `.pth` files. The only non-Python file is certifi's `cacert.pem`.
- Sdists (not used, since wheels exist): build backends are hatchling (uvicorn, with `uv-dynamic-versioning`; httpx; httpcore), flit_core (click, idna), setuptools (anyio, certifi, h11). certifi's and h11's `setup.py` only read the version string (h11 `exec`s its own `_version.py`); nothing downloads or runs other code.
- Entry points, only when called: `uvicorn`, `httpx`, `idna`. **anyio registers a pytest plugin** (`pytest11` → `anyio.pytest_plugin`): loaded in every pytest run; it only adds the `anyio` marker and backend fixtures. Benign; Frisco already has it through fastapi.

## Network and telemetry
- No analytics, update checks or hard-coded hosts in any package: every URL in the source is a docstring or comment (e.g. uvicorn `config.py:34,449`, httpx `_urls.py`).
- uvicorn only listens. Default bind is `127.0.0.1:8000` (`config.py:198-199`); the container must pass `--host 0.0.0.0` deliberately.
- httpx/httpcore/anyio connect only where the caller points them. httpx with `trust_env=True` (default) reads proxy env vars and `SSL_CERT_FILE`/`SSL_CERT_DIR` (`httpx/_config.py:34-37`).

## Secrets and logging
- No package reads credentials. uvicorn env vars: `WEB_CONCURRENCY`, `FORWARDED_ALLOW_IPS` (`config.py:361-366`); `--env-file` needs python-dotenv (standard extra only, `config.py:356`).
- **uvicorn's access log prints the path with the query string** (`protocols/utils.py:57-61`, `h11_impl.py:495-498`). Keep ids and personal data out of query strings, or turn the access log off (`--no-access-log`) and log in Frisco's own structured logger.
- `proxy_headers=True` by default, trusted only from `127.0.0.1,::1` unless `FORWARDED_ALLOW_IPS` is set (`config.py:224,366`). Fine behind the cluster ingress; never set it to `*`.
- `server_header=True` sends `server: uvicorn`; turn it off with `--no-server-header`.

## Cost risk
None. Libraries only; nothing calls a paid service.

## Stack fit
Fits Frisco's Python stack (`CLAUDE.md`): uvicorn is the standard ASGI server for FastAPI. Frisco is on Python 3.12; uvicorn 0.57.0 needs ≥3.11, click 8.5.1 ≥3.10.

## Maintenance
- uvicorn: active (`Kludex/uvicorn`, BSD-3, not archived, pushed 2026-12-22, 106 open issues). **High churn**: 0.55.0 (11-28), 0.56.0 (12-07), 0.57.0 (12-14), 0.58.0 (12-16). Still 0.x, so minors can change behaviour.
- 0.58.0 makes `--http auto` / `--loop auto` prefer the new optional `zttp` / `zuvloop` backends when they are installed. Pinning explicit `--http h11 --loop asyncio` keeps that from changing under us.
- httpx: one stable release in 2026 (0.29.0) plus 1.0 dev builds; the ecosystem (Starlette, google-genai, huggingface-hub) has moved to httpx2.
- h11 and httpcore have not released since 2025-04; they are mature and small. click, anyio, idna, certifi release regularly.

## Risks
1. uvicorn churn on a 0.x line; re-audit before each minor bump.
2. Access log leaks query strings (see above).
3. If someone adds `httpx` later, TestClient still uses httpx2; two HTTP clients in one tree for no gain.

## Usage rules
- `uvicorn==0.57.0` in main dependencies, no extras. Move to 0.58.x only after 2026-12-23 and a changelog read.
- Run as `uvicorn frisco.entrypoints.api:app --http h11 --loop asyncio --no-server-header` (adjust the module path to Frisco's), host `0.0.0.0` only in the container.
- Tests: `httpx2==2.18.1` in the `dev` group only (narrows #307: a direct dev/test dependency is allowed, runtime imports are not); no `httpx`.
- h11, click, anyio, idna stay transitive; the lock pins them. Keep the 7-day cooldown.
