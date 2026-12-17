# Project Index

Last updated 2026-12-16. Folder names are local; the repo column is the GitHub name (they differ for six projects).

| Project | What it is | Status | Repo |
|---|---|---|---|
| [atlas-flow](atlas-flow/) | Atlas, the working copy: multi-agent personal chief of staff (briefs, week plan, people, jobs, news, security center) | Active, last push 2026-12-16 | [saltylvn/atlas-optim](https://github.com/saltylvn/atlas-optim) (private) |
| [atlas-public](atlas-public/) | Atlas, the public showcase copy | Last push 2026-12-11 | [saltylvn/atlas](https://github.com/saltylvn/atlas) (public) |
| [benchmark-ai](benchmark-ai/) | Agent team for construction PMs: checks every job each morning, drafts follow-ups, a person approves | Last push 2026-12-08 | [saltylvn/benchmark](https://github.com/saltylvn/benchmark) (public) |
| [dialed-kitchen](dialed-kitchen/) | iPhone-first grocery price book, meal planner and recipe box | Active, last push 2026-12-11 | [saltylvn/dialed-kitchen](https://github.com/saltylvn/dialed-kitchen) (public) |
| [frisco](frisco/) | Revenue call intelligence pipeline (Python, K8s, KEDA, RabbitMQ); v0.4 spec approved 2026-12-17 | M0 scaffold | [saltylvn/frisco](https://github.com/saltylvn/frisco) (public) |
| [handoff-triage](handoff-triage/) | Human-in-the-loop AI triage for leads, support and email into HubSpot and Slack | Last push 2026-12-10 | [saltylvn/handoff](https://github.com/saltylvn/handoff) (public) |
| [raspberry-pi-5](raspberry-pi-5/) | Always-on Pi 5 home server: Pi-hole + an AI fitness and wellness coach that posts notes into DEVELOP | Live | [saltylvn/raspberry-pi-5](https://github.com/saltylvn/raspberry-pi-5) (private) |
| [scope](scope/) | AI agents for small service businesses: CRM metrics an owner can trust, Slack, and a person approving every action (AWS free tier) | Last push 2026-12-08 | [saltylvn/scope](https://github.com/saltylvn/scope) (public) |
| [saltylvn](saltylvn/) | GitHub profile README | Last commit 2026-11-18 | [saltylvn/saltylvn](https://github.com/saltylvn/saltylvn) (public) |
| [war-room](war-room/) | War Room: read-only dashboard of the Factory pipeline (agents, tickets, PRs, CI) | Last push 2026-12-11 | [saltylvn/the-war-room](https://github.com/saltylvn/the-war-room) (public) |
| [wellness-tracker](wellness-tracker/) | DEVELOP: wellness tracker for weight, workouts and nutrition, with an AI coach | Last push 2026-12-11 | [saltylvn/develop-wellness-tracker](https://github.com/saltylvn/develop-wellness-tracker) (public) |

## Other things in this folder

| Item | What it is |
|---|---|
| `_templates/starter` | Starter scaffold for new projects |
| `_sandbox/`, `_archive/` | Experiments and retired projects |
| `_backups/atlas-optim-history-2026-11-12.bundle` | Git bundle backup of atlas-optim history |
| `_backups/webos-vibehack-tv-setup-2026-11-15.bundle` | Git bundle backup of the LG TV setup (repo: saltylvn/lg-tv-home, private) |

## Moved here from the home folder on 2026-11-20

| Folder | What it is | Note |
|---|---|---|
| [AtlasAutofill](AtlasAutofill/) | Xcode project for the Atlas Safari extension (generated, not a repo) | `atlas-flow/scripts/build-safari-extension.sh` builds into this folder as of saltylvn/atlas-optim#149 (merged 2026-11-21); a branch cut before that still needs `ATLAS_AUTOFILL_DIR=~/Builder/projects/AtlasAutofill` |
| [webos-vibehack](webos-vibehack/) | LG TV home screen setup, 2.3 GB, mostly screensaver media (repo: saltylvn/lg-tv-home, private; upstream OmkarK97/webos-vibehack) | venv paths repointed |
| [n8n-https](n8n-https/) | Docker Compose + Caddy for local n8n over HTTPS | Same folder name, so the Compose project and its volumes are unchanged |
| [_sandbox/flask-app](_sandbox/flask-app/) | Small Flask practice app | venv paths repointed |
| `_archive/home-venv-unused` | Empty Python venv that sat at `~/.venv` (only pip installed) | Safe to delete |
