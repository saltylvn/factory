---
name: new-project
description: Use when starting a new build, client project, prototype, or repo under ~/Builder/projects, or when asked to "spin up", "scaffold", or "kick off" a project.
disable-model-invocation: true
---

# New project

Creates a project in `~/Builder/projects/<slug>` from `_templates/starter`, after the design is approved.

## Steps
1. **Intake** — ask, in one message: name/slug, one-line purpose, client or personal, industry (healthcare → flag HIPAA/PHI now), public or private repo, accent color if it has UI.
2. **Check what exists** — grep `projects/INDEX.md` and `toolbox/registry.md` for overlap; name any repo, template, or tool to reuse instead of writing from scratch.
3. **System design** — run the system-design / brainstorming skill; write the result to `docs/spec.md` content (in chat first). **Stop and wait for approval.** No scaffold before approval.
4. **Scaffold** — `bash ~/Builder/skills/new-project/scripts/scaffold.sh <slug>` (copies starter, `git init -b main`, first commit). Refuses if the folder exists.
5. **Agents** — if the design has agents, keep `src/agents/` and run the install line in `src/agents/README.md`; one eval file per agent. No agents → delete `src/agents/` and `evals/`.
6. **Fill docs** — `docs/spec.md` (approved design), `docs/decisions.md` (first entries + date), `docs/roadmap.md`, a "Not Doing" list. Project `CLAUDE.md`: only what differs from `~/Builder/playbook/stack/default-stack.md`.
7. **Index** — add a row to `projects/INDEX.md` (or run update-index).
8. **Outward actions: ask first, one by one** — GitHub repo (`gh repo create`), Neon project, Vercel project, Inngest app. Free tiers only.

## Done when
Folder exists with a commit, docs filled, INDEX row added, and the user has the list of outward actions taken or pending.
