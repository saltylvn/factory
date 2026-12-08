# Terms: standard SDLC wording, agent names stay
Date: 2026-12-07 · Status: accepted · Design doc: [Switch Factory terms to SDLC wording](https://linear.app/saltylvn/document/design-doc-switch-factory-terms-to-sdlc-wording-e0f68ad4a1c3) · Ticket: OPS-68

## Decision
- Factory prose (README, `playbook/`, `agents/`, every `skills/*/SKILL.md`) uses standard software development lifecycle (SDLC) terms: design doc (was OPORD), ticket (mission), backlog (ops board), approval (green light), status report (sitrep), kill switch (stand down), research or spike (intel), agent name (call sign), operating rules (rules of engagement), ops dashboard (mission control). The full map is the vocabulary table in `README.md`.
- Agent and role names stay: Commander, Overwatch, Planner, Breacher, Sentinel, Recon, Teams, Operators. The **Needs Commander** status stays (it names a role).

## Aliases plan
- This change (batch 1) is prose only. Identifiers keep their old names and prose that names them stays literal: the `/sitrep` and `/stand-down` commands, script and folder names (`stand-down.sh`, `skills/sitrep/`), the `needs-intel` label, the `call-sign:` metadata key, and the routing script's JSON fields (`missions`, `mission`, action `intel`).
- Batches 2 and 3 (later tickets, see the design doc) rename those identifiers. Until each lands, the old name is the only working name, and docs pair it with the new term (for example "the status report (`/sitrep`)").

## Why
The Commander wants each build to teach standard SDLC vocabulary. Military-style terms needed a translation step; SDLC terms map directly to how teams everywhere build software. Agent names stay because they identify who did what in Linear comments (`[Breacher]`, `[Sentinel]`).

## Alternatives considered
- Keep Factory terms with the industry term beside them (PR #18): kept the translation step on every read.
- Rename everything, identifiers included, in one change: one large, hard-to-review diff that breaks commands, labels and the dispatcher's input in one go.
