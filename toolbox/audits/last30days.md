# Audit: last30days (`mvanhorn/last30days-skill`)

## Summary verdict
**Pilot, personal research only, with the usage rules below.** MIT, very active, strong CI and tests, zero Python runtime dependencies, no telemetry found. But it is a large tool (about 127,000 lines of Python) that installs a hook, downloads binaries at first run and can read browser login cookies. Free sources work without any key. Not a project dependency.

Scope of this audit: read, not run. Read in full or in part: plugin manifests, `hooks.json`, `SKILL.md`, `capture_brief_hook.py`, `lib/setup_wizard.py`, `lib/env.py`, `lib/hook_installer.py`, `lib/rust_accel.py`, `lib/hosted.py`, headers of the cookie modules, `SECURITY.md`, and a host list from every `.py` file. Not read: most of the 150+ source modules, the Go MCP server (`mcp/`), the Rust core (`rust/`), the vendored X client.

## Package facts
- Version to pin: **4.9.0** (tag `v4.9.0`, commit `9549d211bc68559e42d29463c6febee29d57a193`). Audited tree: `7b4eb89` (main, 2026-12-07).
- License: MIT (`LICENSE`, `.claude-plugin/plugin.json`).
- Runtime: Python >= 3.12, `dependencies = []` (`pyproject.toml`); standard library only.
- Size: 74 MB clone; `skills/last30days/scripts/` is about 127,000 lines of Python.
- Install paths: Claude Code plugin marketplace (auto-updates, so it cannot be pinned), `npx skills add`, or a manual copy.

## Install scripts
- No package install script. The plugin wires a **Stop hook** (`.claude-plugin/hooks.json`): `python3 skills/last30days/scripts/capture_brief_hook.py`, 5 s timeout, after every turn of every session.
- **First-run setup runs installers** (`lib/setup_wizard.py:167-204`):
  - `brew install yt-dlp` if missing.
  - `npx -y @mvanhorn/printing-press-library@0.1.27 install <slug> --cli-only` for digg, arxiv, techmeme, news-rss, yahoo-finance (`lib/health.py:165,310`). Pinned version; downloads and builds Go command-line tools. These tools are outside the project's security scope (`SECURITY.md`) and were not audited here.
  - A prebuilt Rust binary from the project's GitHub releases (`lib/rust_accel.py:329-444`). SHA-256 is checked against a checksum file from the same release, which proves integrity, not origin.
- This matches the registry red flag "install scripts that download or execute". It is disclosed and runs at setup, not silently at install, which is why the verdict is Pilot and not Hold.

## Network / telemetry
- No analytics or phone-home code found (keyword search over all `.py`; the three hits are Reddit HTML tag names and a job-category list).
- About 70 hosts are contacted, all data sources or optional providers: Reddit, X, YouTube, TikTok, Instagram, Hacker News (Algolia), GitHub, Polymarket, arXiv, Techmeme, USPTO, job boards, plus paid providers only when their key is set (ScrapeCreators, OpenAI, xAI, OpenRouter, Perplexity, Brave, Exa, Serper, Parallel, Apify, Bright Data).
- Hosted mode sends the topic to a remote API only when both `LAST30DAYS_API_KEY` and `LAST30DAYS_API_BASE` are set; there is no built-in endpoint (`lib/hosted.py:1-8`).
- The Stop hook reads up to the last 256 KB of the session transcript to spot a finished brief and saves it to `~/Documents/Last30Days`. No network call in the part read (`capture_brief_hook.py:1-150`); the modules it loads lazily (`lib/brief_capture.py`, `lib/library_index.py`) were only skimmed.

## Secrets
- Keys are read from process env, `~/.config/last30days/.env`, a per-project `.claude/last30days.env`, and the macOS Keychain (`lib/env.py:33-43,490,630`).
- **Browser cookies:** the engine can read Chrome-family (via the Keychain key), Safari and Firefox cookie stores to get X (`auth_token`, `ct0`) and Reddit session cookies (`lib/chrome_cookies.py`, `lib/safari_cookies.py`, `lib/cookie_extract.py`, `lib/reddit_session.py`). Gated by `BROWSER_CONSENT` / `REDDIT_BROWSER_CONSENT` / `FROM_BROWSER`, default off for bare calls (`lib/env.py:121`). The consent question is asked by the model following `SKILL.md`, so the gate is partly a prompt, not only code.
- Hosted client states the key is never printed, logged or stored (`lib/hosted.py`); not verified line by line.

## Cost risk
- $0 with no keys: Reddit (public), Hacker News, Polymarket, GitHub, arXiv, Techmeme, Yahoo Finance, patents, web search through the host.
- Paid only if a key is added. Setup offers ScrapeCreators after the first run; decline it. Bright Data is reported but never installed by setup.

## Stack fit
- Not part of any project build. Fits as a personal research command and as an optional source for Recon research tickets.
- Output is scraped web text: treat it as untrusted data (prompt-injection risk), as with Firecrawl results.
- Scraping rule: the logged-in X and Reddit cookie paths are likely against those sites' terms for automated use. Keep them off.

## Maintenance
- About 82,000 stars, pushed daily, 110 open issues, releases tagged (v4.9.0 current).
- 450 files under `tests/`; 11 workflows including OSV scanner, OpenSSF Scorecard, zizmor, a security workflow and a release checksum step.
- `SECURITY.md` documents what the skill touches and a private reporting path. Only the latest release gets fixes.

## Risks
1. Size: too large to audit fully; trust rests on CI, the maintainer and the parts read.
2. Marketplace install auto-updates, so tomorrow's code is not the code audited.
3. A hook runs on every turn of every session and reads transcript tails (local only, as far as read).
4. Setup installs unaudited third-party binaries (Printing Press tools, yt-dlp, Rust core).
5. Cookie access exists in the code; a prompt-level consent gate is weaker than a code-level one.
6. Single maintainer account owns the plugin, the npm installer package and the release binaries.

## Usage rules
- Install only if wanted for personal research. Prefer a pinned copy of tag `v4.9.0`; if the marketplace is used, accept that it auto-updates and re-audit on a major version.
- Before first use, create `~/.config/last30days/.env` with `FROM_BROWSER=off` and `LAST30DAYS_AUTO_CAPTURE=off` (turns off cookie reads and the capture hook's saving).
- Answer **no** to browser, X and Reddit session questions and to the ScrapeCreators offer. Add no paid keys.
- Never run it inside a client repo with secrets in the working tree; never add a per-project `.claude/last30days.env`.
- Do not wire it into Factory agents until a ticket scopes which sources Recon may use.

## Date
2026-12-08. Auditor: Claude (session with the Commander). Read-only; nothing was installed or run.
