# Decision record v1

One machine-readable record per approval, merge, hold and main-CI outcome, made with or without the Commander. Pattern: **append-only event log** with an **idempotency key** and a **hash chain**. Design: the design doc "Separation of duties and autonomous approval" (Factory project), 3.4 and 3.9. Tool: `skills/dispatch/scripts/decision.sh` (jq only, like `evals/lib/record.sh`). Golden examples: `tests/fixtures/decisions/` (War Room copies them).

Writers: `auto-approve.sh` (approved tickets with a scope hash), `merge-gate.sh` (merges and holds that have a head commit) and `merge-gate.sh watch` call `decision.sh emit` (OPS-178); `/approve` and the dispatch mirror come next. A failed write is reported on stderr and never changes the gate verdict. Stored in `logs/decisions.jsonl` (one canonical JSON record per line) and, per record, in one comment on the Factory decision log issue.

## Commands
| Command | Does |
|---|---|
| `validate <file\|->` | silent exit 0, or the first problem on stderr and exit 2 |
| `build` | gate facts JSON on stdin (a record without `version`, `prev`, and optionally `key`, `at`) to a valid record on stdout; absent `readiness`, `confidence`, `weakest`, `holdReason`, `ref` default to null, `caps`, `checks`, `actors` to `[]` |
| `append` | record on stdin to the log; sets `prev`; a `key` already in the log is skipped (exit 0, no write); refuses to append to a broken chain |
| `emit` | gate facts on stdin to tier by the fixed rules, then `build` and `append`. Optional facts `lines` (> 200 adds cap `lines-over-200`) and `firstMerge` (adds `first-merge-in-repo`). Tier: `approve` for held or `by: commander`; `notify` for caps `lines-over-200`, `first-merge-in-repo` or `identity-warn`; else `autonomous` |
| `comment <file>` | first line `[Overwatch] Decision <kind> <subject> <decision> key=<key>` (subject is `<repo>#<pr>`, or the ticket when there is no PR), then one fenced json block |
| `chain <file>` | checks every record and every `prev`; prints the first break and exits 1 |

Env: `FACTORY_ROOT` (default `~/Builder`), `DECISION_LOG` (default `$FACTORY_ROOT/logs/decisions.jsonl`).

## Schema
Exactly these keys at every level; a field that does not apply is `null` (or `[]` for lists). Anything else fails validation.

| Key | Type |
|---|---|
| `version` | `1` |
| `key` | idempotency key (below), 1-200 chars of `A-Za-z0-9:#/._=-` |
| `kind` | `approve` `merge` `outcome` |
| `decision` | `approved` `merged` `held` `main-ci-green` `main-ci-red` |
| `at` | ISO 8601 UTC, `YYYY-MM-DDTHH:MM:SS[.f]Z` |
| `by` | `auto-approve` `merge-gate` `commander` |
| `tier` | `autonomous` `notify` `approve` (design 3.9) |
| `factorySha` | 40 lowercase hex: the Factory commit whose gate ran |
| `subject` | `{ticket: "OPS-61", repo: "owner/name", pr: int>=1\|null, headSha: 40hex\|null, mergeSha: 40hex\|null}` |
| `scope` | `{hash: 12hex\|null, approvedHash: 12hex\|null}` |
| `readiness` | `null` or `{maker, checker: null\|{...}, final}`, each `{clarity, complexity, verifiability}` as integers 1-3 |
| `confidence` | `null` or `{proposed, final}`, each `{risk, performance, security, correctness, reversibility}` as integers 1-3 |
| `weakest` | `null` or `{part: <a confidence part>, score: 1-3}` |
| `caps` | list, no duplicates, from the caps vocabulary |
| `checks` | list of `{name, result}` from the check vocabulary; `result` is `pass` `fail` `skip` |
| `holdReason` | `null` or a hold reason from the vocabulary |
| `evidence` | `{ticketUrl, prUrl, reviewUrl, ciRunUrl, approvalUrl}`, each a URL or `null` |
| `actors` | list of `{claim, system: github\|linear, login, id: int>=0\|uuid, verified: bool}`; `claim` is `planner` `breacher` `sentinel` `overwatch` `merger` `commander`; `login` matches `[A-Za-z0-9][A-Za-z0-9-]{0,38}` plus optional `[bot]` |
| `ref` | `null` or the `key` of the decision an outcome refers to |
| `prev` | `genesis` or the sha256 (64 hex) of the previous record's canonical JSON (`jq -S -c`) |

## Fixed vocabularies (no free text anywhere)
- **caps:** `risky-path` `lines-over-200` `ac-gap` `test-only-safety-file` `first-merge-in-repo` `identity-warn` `human-label` `factory-repo`
- **check names:** `ci` `sentinel` `risk` `labels` `settings` `identity` `scope`
- **holdReason:** `confidence:<part>=<1|2>` (part one of the five), or the gate reasons `ci` `sentinel` `labels` `settings` `settings-dirty` `settings-unreadable` `settings-changed-unaudited` `risk` `merge` `state` `input` `kill-switch` `approval:edited` `identity` `identity:<claim|review|author|verifier>` `attest:missing`
- **URLs:** `https://github.com/<subject.repo>/...` or `https://linear.app/saltylvn/...`; characters `A-Za-z0-9._~/?#=&%+:@-` only, no `..`. IDs and SHAs are matched by pattern (ticket `OPS-61`, repo `owner/name`, SHAs lowercase hex).

Adding a value is a schema change: edit this file, `decision.sh` and the tests together.

## Idempotency keys
The key is derived from the fields and checked against them, so a record cannot carry a key for another decision.

| Record | Key |
|---|---|
| kind `approve` | `approve:<ticket>:<scope.hash>` |
| kind `merge`, `merged` | `merge:<repo>#<pr>:<headSha>` |
| kind `merge`, `held` | `hold:<repo>#<pr>:<headSha>:<holdReason>` |
| kind `outcome` | `outcome:main-ci:<mergeSha>` |

## Rules between fields
- Allowed `decision` per kind: approve `approved`; merge `merged` `held`; outcome `main-ci-green` `main-ci-red`. Allowed `by`: approve `auto-approve` `commander`; merge `merge-gate` `commander`; outcome `merge-gate`.
- `held` and any `by: commander` need `tier: approve`.
- approve: `subject.pr`, `headSha`, `mergeSha`, `holdReason` and `ref` are null; `scope.hash` is set. v1 has no "approval skipped" record (a hold key needs a PR); the gate keeps its own skip log.
- merge: `pr` and `headSha` set, `ref` null. `merged`: `mergeSha` set, `holdReason` null. `held`: `mergeSha` null, `holdReason` set.
- outcome: `mergeSha` set, `holdReason` null, `ref` is the `merge:` key of the merge it judges.
- `evidence` URLs must be under the subject repo (GitHub), or an old-tracker ticket URL (`linear.app/saltylvn/...`, kept so the hash chain of records written before 2026-12-10 still verifies).

## Tamper detection
Detect, not prevent. The hash chain breaks at the first record after any edit, deletion or reorder (`chain` prints that line). Queue comment checks, reconcile and the War Room cross-checks come in later tickets.
