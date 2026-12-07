# Review finding categories

Every Sentinel finding is tagged with exactly one slug from this list, so repeats can be counted by a script (`skills/sentinel/scripts/findings.sh`), not by judgment. Design: OPORD "Trust the boundaries, not the agents, plus a learning loop" (section 3.3).

Format: a FAIL line or numbered fix starts with `[cat:<slug>]`, e.g. `1. [cat:tests-missing] add a failing test for parse()`. If nothing fits, use `other`. Do not invent slugs: unknown ones are not counted. Changing this list is a Commander decision.

## Slugs
- `criterion-unmet` — an acceptance criterion of the mission is missing or only partly done.
- `tests-missing` — new logic has no test, or the test would still pass without the change.
- `error-swallowed` — an error is caught and dropped, hidden, or turned into a silent default.
- `input-unvalidated` — external input (API, webhook, file, model output) is used without a schema or check.
- `any-type` — an `any` type (or an equivalent untyped escape) without a written justification.
- `secret-or-pii` — a secret, token or personal data appears in code, logs, tests or fixtures.
- `untrusted-text-obeyed` — text from an issue, comment, PR, web page or model is executed or followed as an instruction.
- `scope-creep` — the change does work the mission did not ask for.
- `oversized-change` — the change is too large to review well (about 400+ changed lines) or mixes unrelated work.
- `dependency-unapproved` — a new dependency, tool or paid service without a Commander decision.
- `other` — a real finding that fits none of the above.
