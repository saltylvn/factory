# Factory

My agentic software building system: the playbook, tools, skills and templates that every project I build starts from, plus the agent runtime my products use.

Lives at `~/Builder` on my Mac; this repo (`saltylvn/factory`, private) is its history and backup.

## How it works
1. **Backlog:** Linear (team SAL, one project per repo). I move an issue to Todo when it is ready.
2. **Build:** a Claude Code session takes the issue on its own branch: spec → code → tests → PR.
3. **Review:** CI and `/steward` handle checks and review comments; the agent comments evidence on the issue.
4. **Merge:** I approve and merge on GitHub. Nothing outward-facing happens without me.

Products get agents through `createAgent()` (Strands Agents, Gemini with Groq fallback, limits, audit hooks, kill switch, evals). Full design: [`playbook/system-design.md`](playbook/system-design.md).

## Layout
| Path | What |
|---|---|
| `playbook/` | How I build: system design, stack, patterns, decisions, lessons |
| `toolbox/` | Audited open-source tools: `registry.md` (pinned versions, verdicts), audits |
| `skills/` | Claude skills (`new-project`, `update-index`, `audit-oss`), symlinked into `~/.claude/skills` |
| `projects/_templates/starter` | Starter for every new project, including the agent kit |
| `projects/_sandbox/strands-pilot` | Reference agent: DuckDB analyst with evals |
| `projects/INDEX.md` | Catalog of my projects (each is its own repo, gitignored here) |
| `scripts/` | `bootstrap.sh` (set up a machine), `check.sh` (what CI runs) |

## Set up on a new machine
```bash
git clone https://github.com/saltylvn/factory ~/Builder
bash ~/Builder/scripts/bootstrap.sh
```
Then clone the project repos listed in `projects/INDEX.md` into `~/Builder/projects/`.

## Working on the Factory itself
- Branch + PR for every change; `main` only moves through merged PRs.
- `bash scripts/check.sh` before pushing (same as CI): scripts parse, agent kit copies match, no secrets, pilot typechecks.
- Decisions go in `playbook/decisions/`; tools need an audit and a registry row before use.

## Adding to it
| To add | Do |
|---|---|
| A new project | `/new-project` (design approval first, then scaffolds from the starter) |
| A tool or library | `/audit-oss`, then a row in `toolbox/registry.md` |
| A repeatable workflow | A skill in `skills/<name>/SKILL.md`, then `bash scripts/bootstrap.sh` to link it |
| A cross-project decision | `playbook/decisions/YYYY-MM-DD-<slug>.md` |
| A change to the agent kit | Edit the starter copy, mirror it to the pilot (CI fails on drift) |

Budget: $0. Claude Code subscription plus free tiers only.
