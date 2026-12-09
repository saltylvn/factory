# Guarded and Express modes: risk-based approval as policy as code
Date: 2026-12-09 · Status: accepted (design doc "Guarded / Express modes, prototype lane and War Room Setup"; built in OPS-83, 84, 85, 88, 170, 91)

## Decision
The Factory runs in one of two modes, set per repo in the Linear "Factory settings" doc. Operating rules: `playbook/patterns/modes.md`.

- **Guarded = human-in-the-loop.** The Commander approves every ticket (Backlog → Todo) and merges every PR. This was the only mode before, and it stays the default.
- **Express = human-on-the-loop.** Agents keep moving and the Commander watches. Low-risk work is approved and merged by fixed rules; risky work still waits for the Commander.

### Risk-based approval as policy as code
This is risk-based change approval (ITIL's *standard* vs *normal* changes): a change that matches a pre-approved low-risk pattern skips the human review, and anything else goes to a human. The policy is code, not agent judgment:
- `ops/risky-paths.txt` + `risk-check.sh`: the risky-change list (safety rails, CI and deploy, dependencies, data and secrets, the list itself). Changing the list is itself risky.
- `auto-approve.sh`: Backlog → Todo only for `agent-ok`, not `human`, every blocker Done, repo express or prototype.
- `merge-gate.sh`: merges only when all 5 checks pass (CI green on the head, Sentinel APPROVE on the head, labels, settings, risk). It is a script run inline by dispatch. Breacher and Sentinel cannot merge.
Every rule has tests, so a change to the policy goes through a PR and Sentinel like any other code.

### Fail-closed defaults
Anything unknown or unreadable makes the Factory **more** careful:
- Settings doc missing, invalid or edited without an audit comment → Guarded (`settings.sh`, `settings-audit.sh`).
- A repo not listed → guarded. The factory repo is never `prototype`. Product repos read as `off` while Factory-first is on.
- Any gate check missing or unreadable → hold, and the ticket goes to Needs Commander with the reason.
- `MERGE_GATE_ENABLED` ships unset, so every PR is held until the Commander turns it on. The preconditions for turning it on, and for setting any repo to Express, are listed in `playbook/patterns/modes.md` (sections "Merge gate" and "Who may change the settings"). OPS-165 alone is not enough.
- Express builds run only as hooked `breacher` subagents, never as a main-session `/breach` (OPS-194, option (a) in `playbook/patterns/modes.md`).
- A red `main` after an auto-merge → `logs/express-paused`, every PR held, revert command posted. The gate never reverts by itself.
- The kill switch, daily caps and agent guards hold in both modes.

### Merge alert (updates the OPS-45 decision)
OPS-45 chose a GitHub App identity for agents plus a detective workflow on `pull_request: closed` + `merged` that flagged any merge whose `merged_by` is a `[bot]`. With Express, some merges are made by the merge gate instead of the Commander, so the rule becomes:

> Flag any merge where `merged_by` is not the Commander **and** the squash commit does not carry the `Merged-by: merge-gate` trailer.

- The gate runs `gh pr merge` with the Commander's local login today, so its merges show `merged_by` = the Commander and pass; the trailer identifies them in history and keeps the rule correct if the gate later gets its own identity (OPS-176 roles).
- A merge by the agent App (`*[bot]`) or any other login without the trailer is flagged.
- **Limits (accepted):** it detects after the fact and cannot block. The trailer is plain text, so anything that can merge can forge it; and an agent running `gh` as the Commander is indistinguishable from the Commander. Prevention comes from credentials (the one-repo App token cannot be used outside the scripts that mint it) and from the gate's own log (`logs/merge-gate.tsv`), which the Commander can match against trailered merges.
- The workflow itself is not built yet; this updates its design.

## Alternatives considered
- **GitHub branch protection or rulesets** (required reviews, required status checks, restrict who can merge). The standard answer, but not available for private repos on a personal GitHub Free plan (OPS-45, from GitHub's docs). Rejected: $0 budget.
- **Free org + read-only machine user that opens PRs from a fork.** Real prevention at $0, but moves the repo and needs a live fork test. Kept as a later option.
- **GitHub native auto-merge.** Depends on branch protection (required checks), so same blocker; it also could not check Sentinel's verdict or the risk list.
- **Agent decides the merge.** Rejected: a merge must come from fixed checks, never judgment.
- **Settings in a repo file (`config/modes.json`)** instead of the Linear doc: git history for free, but every mode change needs a PR. **Vercel Global Config:** a new service plus a token on the Mac. Both rejected in the design doc.

## Trade-offs
- Express can merge a low-risk bug the Commander would have caught; the main-CI watch and revert command limit the damage, and risky paths never auto-merge.
- More rules, more tests: every policy change is a PR. That cost is the point.
