# Usage efficiency and memory

Dated 2026-12-09 (OPS-201). The rules for spending the $20-plan budget on agent runs, the lean `CLAUDE.md` budget, and where each kind of memory lives. Checked by `tests/usage-doc.test.sh`.

## Model ladder

- **Sonnet is the default** for builders. The Sentinel slice runners (`sentinel-team`) also run on Sonnet.
- **Opus for hard planning and the reviewer (Sentinel)**, per the Commander's later 2026-12-09 order (OPS-246), which reverses the same-day Sonnet order (OPS-235). Planner (design-doc decisions) stays on Opus.
- **Reviewer model is the Commander's order, not a measured result.** The OPS-185 eval no longer gates the model choice.
- **Haiku for grunt work**: status reports, recon, research, doc and template chores, lookups.
- **Up one model after two misses**: if a task fails twice on its current model, move it up one step (Haiku to Sonnet, Sonnet to Opus). Never start higher than the table says.
- The model per role lives in the `model` column of `ops/identities.tsv` once it exists; this table must match it.

| Role or task | Model |
|---|---|
| Planner (hard planning), Sentinel (reviews) | Opus |
| Breacher (builds), Sentinel slice runners | Sonnet |
| Recon, status, research, doc/template chores, lookups | Haiku |

## Sessions

- Keep sessions short: one ticket per session.
- Run `/clear` between tickets so old context does not bill on every turn.
- Keep about 4 to 5 builders running at once; more adds queueing and token spend without speed.
- No extra review rounds beyond the 3-round cap, and one fix round per PR head.

## CLAUDE.md budget

- Builder's `CLAUDE.md` is at most 60 lines. Every line is loaded into every session, so every line costs tokens everywhere.
- Put detail in `playbook/` and link to it; `CLAUDE.md` holds the map and the rules only.
- `tests/usage-doc.test.sh` counts the lines and fails over 60.

## Memory

Four homes, each with one job. Never duplicated: a fact lives in one place, and the others link to it.

- **Auto-memory** (`~/.claude/projects/.../memory/`): the Commander's preferences and working style.
- **`playbook/lessons.md`**: project lessons, what worked and what broke (format checked by `scripts/lessons-format.sh`).
- **`playbook/decisions/`**: cross-project decisions, one file each.
- **Repo `CLAUDE.md`**: rules every session must follow, kept within the budget above.

If a fact fits two homes, pick the one with the owner who must act on it, and link from the other.
