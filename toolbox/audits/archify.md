# Audit: Archify (`tt-a1i/archify`)

## Summary verdict
**Pilot, as a personal skill for diagrams and explainers.** Apache-2.0, very active, no runtime dependencies, no hooks, no telemetry found, local servers bind to loopback only. Two things to manage: a daily version check that calls `archify.si`, and the recommended installer, which pulls from the website with an unpinned `npx skills@latest`. Install a pinned copy from the Git tag instead.

Scope of this audit: read, not run. Read: `llms.txt`, both `SKILL.md` files, `archify/package.json`, `scripts/check-update.mjs` (header, network and disable paths), `scripts/update-contract.mjs`, `references/update-awareness.md`, `renderers/shared/brand-marks.mjs` (fetch path), `modules/code-analysis/lib/pull-request.mjs`, `bin/preview.mjs` and `modules/code-analysis/bin/serve.mjs` (listen calls), CI workflow, `SECURITY.md`, plus searches over all scripts for network, subprocess, telemetry, home-folder and env-var use. Not read: most of the 393 `.mjs` files, the bundled Python/Java/TypeScript extractors in `modules/code-analysis`, the website and viewer source.

## Package facts
- Version to pin: **3.3.5** (tag `v3.3.5`, commit `9045d28304f325409b5170198633bb653fc203b9`). Audited tree: `6aeebd3` (main, 2026-12-09 +0800).
- License: Apache-2.0 (`archify/LICENSE`, `archify/package.json`); an additional `LICENSE-MIT` and `THIRD_PARTY_NOTICES.md` cover bundled parts.
- Two skills: `archify/` (25 MB, 160-line `SKILL.md`) and `archify-pr/` (40 KB, 99-line `SKILL.md`). Both have valid Agent Skills frontmatter (`name`, `description`, `license`, `metadata`).
- Runtime: Node >= 18. `archify/package.json` has **no dependencies**; a vendored `three.min.js` is the only large third-party file seen. No native binaries, `.node` or `.wasm` files.
- Repo: about 106,000 stars, created 2026-04-15, pushed daily, 373 open issues.

## Install scripts
- No `preinstall` / `install` / `postinstall` in `archify/package.json`. No plugin manifest and **no hooks**.
- The documented installer is `npx -y skills@latest add https://archify.si ...` (`llms.txt`). That runs an **unpinned** third-party CLI (`skills`, not in the registry) and fetches the skill from the project's website (served through Cloudflare), not from the Git tag. The repo itself pins `skills` at 1.7.0 for its own tests.
- Safer path with the same result: copy `archify/` and `archify-pr/` from a clone of tag `v3.3.5` into `~/.claude/skills/`, then run `node ~/.claude/skills/archify/bin/archify.mjs doctor`.

## Network / telemetry
- No analytics or phone-home code found (keyword hits are diagram example names and brand lists).
- **Update check:** `finalize` and `deliver` run a bounded check of `https://archify.si/skill-updates/archify/stable.json` at most once per 24 hours (1 s timeout, 32 KB cap, `scripts/check-update.mjs:28-34,1399`, `scripts/update-contract.mjs:3`). It reads a manifest and shows a notice; by its own contract it "never downloads, installs, or executes an update" (`references/update-awareness.md`). The request reveals the IP address and timing to the site; headers sent are only `accept`. Turn off with `ARCHIFY_UPDATE_CHECK_DISABLED=1` (`check-update.mjs:57`). The manifest summary is treated as untrusted text by the skill's own instructions.
- **Brand marks:** when a diagram references a brand link, `renderers/shared/brand-marks.mjs` fetches the logo with DNS-pinned requests, a redirect cap and size checks; private addresses are refused unless `ARCHIFY_BRAND_ALLOW_PRIVATE` is set.
- **PR walkthroughs:** `modules/code-analysis/lib/pull-request.mjs:33-40` calls `api.github.com` and sends `GH_TOKEN` / `GITHUB_TOKEN` when set, to GitHub only, `redirect: 'error'`.
- **Local servers:** preview and the code-analysis UI listen on `127.0.0.1` with a random port and a per-session token (`bin/preview.mjs:24,510`, `modules/code-analysis/bin/serve.mjs:366`).

## Secrets
- Env vars read: `GH_TOKEN` / `GITHUB_TOKEN` (GitHub API only), and `ARCHIFY_*` settings. No key is required for diagrams.
- Code-backed diagrams and Architecture Diagnosis read the repository in the working directory and run `git`; output HTML embeds what it found, so a diagram of a private repo is itself private.
- Writes go to `.archify/` under the working directory and an update-state cache under the user cache folder; `archify-pr` looks for the sibling skill under `~/.claude/skills/archify`.

## Cost risk
- None. No paid service, no model calls of its own; it runs inside the host agent.

## Stack fit
- Good fit for design docs, architecture diagrams and PR walkthroughs (Planner docs, War Room and Factory explainers). Output is standalone offline HTML.
- Overlaps with the artifact diagram tooling already in Claude; use Archify where a validated, exportable diagram is wanted.
- `archify-pr` offers a diagram during PR preparation. Keep it out of Breacher and Sentinel runs until a ticket scopes it, so agent PR flow stays unchanged.

## Maintenance
- Releases tagged (v3.3.5 current); 337 files under `test/`; CI pins actions by commit SHA and installs with `--frozen-lockfile --ignore-scripts`.
- `SECURITY.md` with private reporting. Single maintainer account; very fast-moving (daily pushes).

## Risks
1. Size: 25 MB and hundreds of scripts; not fully read.
2. The recommended installer is unpinned and pulls from the website, not the audited tag.
3. Daily call to `archify.si` unless disabled.
4. Subprocess use is widespread (git, browser opener, optional Java/Python/Go extractors for code analysis); these run only for the matching features.
5. Diagrams of private code contain private details; treat the HTML like the source.

## Usage rules
- Install by copying tag `v3.3.5` into `~/.claude/skills/` (global, Claude Code only). Do not use `npx skills@latest add https://archify.si`.
- Set `ARCHIFY_UPDATE_CHECK_DISABLED=1` in the shell profile; update by hand after re-checking the changelog, re-audit on a major version.
- Do not commit `.archify/` folders from client repos; add `.archify/` to `.gitignore` where it is used.
- Do not publish or share a code-backed diagram of a private repo without checking its contents.
- Not wired into Factory agents until a ticket scopes it.

## Date
2026-12-08. Auditor: Claude (session with the Commander). Read-only; nothing was installed or run.
