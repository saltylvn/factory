# Modes: Guarded and Express

How dispatch knows the Factory's mode and each repo's setting on every run. Design doc: "Guarded / Express modes, prototype lane and War Room setup" (Factory project). Decision record: `playbook/decisions/2026-12-09-guarded-express-modes.md`. Anything unreadable means **Guarded** (fail closed).

## Operating rules for each mode
| | Guarded (human-in-the-loop) | Express (human-on-the-loop) | Prototype lane (sandbox repos) | Off |
|---|---|---|---|---|
| Ticket approval | Commander (`/approve`) | `auto-approve.sh` for agent-ok, not human, blockers Done | as Express | no dispatch actions |
| Caps | 6 Breacher/day, 2 per run | 10/day, 3 per run; a run under 18 minutes after the last is skipped (20-minute cadence) | as Express | — |
| Sentinel review | every PR | every PR | every PR | — |
| Merge | Commander | `merge-gate.sh` if all 5 checks pass, else Commander | gate, without the 400-line limit; registered deps allowed | — |
| Risky change (`ops/risky-paths.txt`, `customer-facing`) | Commander | Commander | Commander | — |

**Schedule:** dispatch is meant to run every 20 minutes in every mode (README); only Express skips a run that comes under 18 minutes after the last one (`mode.sh`). Guarded never skips.

**In every mode:** agents never decide a merge (Breacher and Sentinel cannot merge; only the gate script or the Commander); the kill switch, daily caps and agent guards hold; nothing pushes to `main` directly; secrets, real data and promoting a prototype into a product repo stay with the Commander.
**Commander in Express:** watch the status report and War Room, answer Needs Commander (holds and risky changes), and delete `logs/express-paused` only after `main` is green again.
**Express is not on yet:** see the preconditions under "Who may change the settings" and "Merge gate".

## Where the settings live
**`ops/factory-settings.md`** in the repo, changed only by a pull request the Commander merges (the path is on `ops/risky-paths.txt`, so no agent can merge a change to it). Since phase 6 (decision record `2026-12-10-github-system-of-record.md`) it replaces the Linear document of the same name, which can no longer be read (the connector was removed on 2026-12-10).
Read it with `bash skills/dispatch/scripts/settings-main.sh <root> ops/factory-settings.md`: it prints `STATE=ok` and the copy merged on the remote `main` branch, verified against its own git blob sha, or `STATE=dirty|unreadable` (on either, dispatch holds and uses Guarded; this is wired in phase 6 step 5). Drop the first line (`STATE=ok`) and pipe the rest into `skills/dispatch/scripts/settings.sh` (it would read that line as prose, harmlessly, but the content is the document). Dispatch itself is switched from the Linear document to this read in phase 6 step 5; until then the paragraphs below that mention Linear describe the old flow.

The doc holds prose plus exactly **one** fenced `json` block:

```json
{
  "version": 1,
  "mode": "guarded",
  "repos": {
    "saltylvn/the-factory": "guarded",
    "saltylvn/the-war-room": "guarded"
  },
  "updatedAt": "2026-12-08T00:00:00Z"
}
```

| Field | Values |
|---|---|
| `version` | `1` |
| `mode` | `guarded` or `express` (the Factory-wide mode) |
| `repos` | object of `"<owner>/<repo>": "guarded" \| "express" \| "prototype" \| "off"` |
| `updatedAt` | ISO 8601 date-time of the last edit |

A repo that isn't listed means `guarded`.

## settings.sh
```bash
bash ~/Builder/skills/dispatch/scripts/settings.sh <file>   # or pipe the doc markdown on stdin
```
Prints `MODE=<mode>`, then one `REPO <owner/repo> <setting>` line per listed repo (sorted). Always exits 0.

**Fail closed:** no json block, more than one, an unclosed block, bad JSON, `version` not 1, an unknown enum, a repo name that isn't `owner/repo`, or a missing/non-ISO `updatedAt` → `MODE=guarded`, `REPOS=none`, one-line reason on stderr. Dispatch keeps running in Guarded.

## Locked rules (enforced in settings.sh, not only in the doc)
- **Factory first:** while `FACTORY_FIRST=1` (default; any value other than `0` counts as on), a product repo set to `express` or `prototype` is read as `off`. Product repo = not the factory, not war-room, and not a registry row (`ops/projects.tsv`) whose local path is under `projects/_sandbox/`. `guarded` and `off` are unchanged.
- **The factory repo is never `prototype`:** it is read as `guarded`.

Each override prints a one-line note on stderr. Changing a locked rule is a Commander decision.

## What dispatch does with it (OPS-85)
- **Every run:** `mode.sh` (doc on stdin) logs `MODE=<mode>` to `logs/dispatch.log` and saves the repo settings to `logs/dispatch-settings`. `caps.sh` reads today's latest MODE line; none → Guarded.
- **Guarded:** today's behavior (6 Breacher/day, 2 per run, or the sprint caps). Only the Commander moves tickets to Todo (`/approve`).
- **Express:** at least 10 Breacher/day and 3 per run. A run under 18 minutes after the last one is skipped (20-minute cadence, 2-minute jitter tolerance) (`logs/dispatch-last-run`). `auto-approve.sh` moves a Backlog ticket to Todo only if it is agent-ok, not human, every blocker is Done, and its repo is express or prototype; the comment is `[Overwatch] Auto-approved (Express) scope=<hash|none>` (the approved scope revision, `skills/approve/SKILL.md`).
- **Off (any mode):** `route.sh` gives a repo set to `off` no actions at all. With Factory-first on, a product repo set to `express` or `prototype` reads as `off`, so it gets no dispatch actions either. Every snapshot mission must carry `project` (route.sh exits 2 without it).
- The kill switch and the daily caps hold in both modes. The schedule itself (hourly vs every 20 minutes) is a Commander step on the scheduled task.

## Merge gate (OPS-88)
`skills/dispatch/scripts/merge-gate.sh <owner/repo> <pr>` (dispatch Step 4c; no agent judges a merge) merges a PR only when all 5 checks pass, in order: `ci` (green on the head commit), `sentinel` (the latest `[Sentinel] Round N/3` verdict on the head commit, from a review by the registry's sentinel `github_login` (`IDENTITY_MODE=strict`, the default; `legacy` uses `MERGE_GATE_REVIEWER` in `ops/dispatch.env`), state COMMENTED or APPROVED, whose body starts with that line, is APPROVE, so a new push voids it; no open GitHub "changes requested"), `labels` (ticket agent-ok, not human; PR not `customer-facing`; the PR body closes the ticket), `settings` (`MERGE_GATE_ENABLED=1`; repo express with mode express, or prototype; held while `logs/express-paused` exists), `risk` (`risk-check.sh` exits 0, prototype lane for prototype repos; the head is unchanged after it). Two more holds sit between `sentinel` and `labels` (SLTY-179/182/183): in strict mode `identity:author|review|<claim>` (the PR was opened by the Breacher App and every `[Sentinel] Round` review was posted by the Sentinel App, by GitHub user id through `scripts/verify-actors.sh`; the registry is `ops/identities.tsv`) and, in both modes, `attest:missing` (a `factory-attest` check run from the `Attest` workflow succeeded on the head; an API-made check has no workflow name and does not count). Strict mode merges with `app-token.sh merger` for that one call and holds `merge` without a token; legacy merges with the ambient login and the merge detail says `identity=legacy`. Every `ops/dispatch.env` value is read from the copy merged on `main` on GitHub (`settings-main.sh`, OPS-238), never the local checkout's `HEAD`, so no local commit, branch or amend can switch the gate on; an unreadable remote copy holds (`settings-unreadable`).
- **Do not enable Express on any repo until OPS-165 is merged** (only Sentinel may post PR reviews; with one shared GitHub account, the reviewer login alone does not stop an agent approving its own PR). The gate enforces it: `MERGE_GATE_ENABLED` ships unset in `ops/dispatch.env`, so every PR is held until the Commander sets it to 1 after OPS-165. `MERGE_GATE_ENABLED` must not be set until OPS-165, which also protects `ops/dispatch.env` on disk, is merged; changes to that file in a PR are always risky (`ops/risky-paths.txt`). An edited Sentinel verdict review on the head is always held (`approval:edited`).
- **OPS-165 is necessary, not sufficient:** its guard is text matching, so `MERGE_GATE_ENABLED` stays unset until all of these land: OPS-176 (agent registry and tokens), OPS-179 (a separate reviewer identity the gate checks), OPS-192 (the gate reads the committed settings file, not the copy on disk) and OPS-194 (inline runs have no guard hook).
- **The guard is defence in depth, not the boundary:** line-based shell parsing is a leaky control; the boundary is separate identities (OPS-176, OPS-179). The FACTORY_* env-var denylist is text matching too: building the name at run time, ANSI-C quoting and python one-liners evade it.
- **Merge:** a squash merge pinned to the checked head commit (`--match-head-commit`) with the body `Merged-by: merge-gate`, the line `[Overwatch] Auto-merged <repo>#<n>` in `logs/dispatch.log` (skipped by `budget.sh` and `metrics.sh`; not mirrored to Linear), a row in `logs/merge-gate.tsv`, and the ticket set to Done.
- **Hold:** `GATE=hold REASON=<check>`; the ticket goes to Needs Commander with the reason, once per head commit and reason. Anything missing or unreadable is a hold (fail closed). A merged or closed PR is skipped (idempotent).
- **Watch:** every run, `merge-gate.sh watch` checks the base branch CI on each auto-merge commit. Red → `logs/express-paused` (the gate holds every PR until the Commander deletes it; the settings doc has no write path yet, so also set the mode to guarded there), the exact `git revert` command, and Needs Commander. It never reverts.

## Merge alert (OPS-45 design, updated for Express)
A detective control on GitHub Free (branch protection is not available for private repos): a workflow on `pull_request: closed` with `merged == true` **flags any merge where `merged_by` is not the Commander and the squash commit does not carry the `Merged-by: merge-gate` trailer.**
- The gate merges with the Commander's local login today, so its merges pass on `merged_by`; the trailer marks them in history and keeps the rule right if the gate gets its own identity (OPS-176).
- A merge by the agent App (`*[bot]`) or any other login without the trailer is flagged.
- Limits: it detects after the fact and cannot block; the trailer is plain text and can be forged by anything that can merge; an agent running `gh` as the Commander looks like the Commander. Match trailered merges against `logs/merge-gate.tsv` to audit.
- The workflow is not built yet (design only).

## Who may change the settings (OPS-170)
**Preconditions for Express: do not set any repo or the mode to `express` until OPS-165 and OPS-170 are merged and these three follow-ups are done:**
1. A PreToolUse hook on `save_document` that refuses the settings doc id (`factory-settings-98355a6462a6`), so Planner's prompt rule becomes code.
2. War Room posts the audit comment as its own Linear user (app actor or second member, free tier), and `settings-audit.sh` matches that author id.
3. The OPS-165 guard refuses agent comments whose body starts with `[Commander]`.

- **Prevention:** only Planner's agent holds a Linear document-write tool (`save_document`, for design docs; its skill text forbids editing this doc, a prompt rule only). Every other Linear-writing skill lists it in `disallowed-tools`. `tests/agent-tools.test.sh` fails if any other agent or skill grants one, if an agent has no `tools:` line (that means every tool), or if an agent grants a whole MCP server.
- **Detection** (an allowlist cannot scope to one doc): every dispatch run pipes the doc (`updatedAt`, `updatedBy`, content) and the Factory project's comments into `skills/dispatch/scripts/settings-audit.sh`. It logs `updatedAt` and the last editor to `logs/settings-doc.tsv`. The doc counts as audited only when a comment exactly in the War Room Setup format (`[Commander] Mode → <mode>; repos: <repo>=<setting>, ...`) with the doc's mode and repos was created at or after the doc's `updatedAt`. Otherwise (or if either read fails) it holds: `auto-approve.sh` approves nothing and `merge-gate.sh` holds with `REASON=settings-changed-unaudited`, because both act only on the exact doc text audited this run (`logs/settings-audited`, a sha256; `mode.sh` deletes it at every run start, so a run that skips the audit holds). Dispatch passes the doc it read at Step 1a to every later step and does not re-read it, so **an edit made during a run is only caught on the next run**. A comment in the same second as the edit counts as audited (times compare to the second; it must still match the doc's mode and repos). Dispatch escalates on the `Factory settings changed without audit` issue.
- **Changing the settings:** save from War Room Setup (it writes the doc and the audit comment). A hand edit in Linear holds the Factory until re-saved from Setup.
- **Open route (forged audit):** agents and the Commander share one Linear identity, so the audit comment is matched on content and time, not author. Any agent with `save_comment` (Breacher, Recon, Sentinel, Planner, inline dispatch) can post a matching `[Commander] Mode → …` comment on the Factory project; with Planner's `save_document` (or Planner plus any other agent) the doc can be edited and "audited", and `logs/settings-doc.tsv` shows the same editor as a real save. This mechanism cannot detect that; follow-ups 1–3 above close it. Agents must never post a `[Commander]` comment (`agent-comms.md`).

## Seed document
The seed "Factory settings" doc holds the block above (mode guarded; factory and war-room guarded). Linear: [Factory settings](https://linear.app/saltylvn/document/factory-settings-98355a6462a6) (Factory project → Documents).

## Steering the order (OPS-105)
Dispatch works the board in a fixed order, computed by `route.sh` (never agent judgment), before the per-run caps cut the rest:
1. Repos set to `off` get nothing.
2. **Project priority** in Linear: Urgent, High, Medium, Low, then No priority.
3. **Ticket due date**: nearest first; no due date last.
4. **Ticket priority**: Urgent → No priority.
5. Ties: in-flight work first (escalate, research, review, fix, build), then the oldest ticket.

To steer the team, set the project's priority and the tickets' due dates (and priority) in Linear; Linear is the one place to set them. Each logged action carries its key (`:ord=p2.d20261210.t1`, `-` = not set) in `logs/dispatch.log`, so the order can be audited.

## Express builds run only as hooked subagents (OPS-194)
**Decision: option (a).** In Express, a build or fix runs only as the hooked `breacher` agent (dispatch Step 4 sends it via the Agent tool; `agents/breacher.md` carries the PreToolUse hook `agent-guard.sh breacher`). A main-session `/breach` or `/dispatch` has no guard hook, so it could post reviews, sign as `[Sentinel]` or edit settings; Express never relies on it.
- `skills/breach/SKILL.md` refuses to build inline unless the mode read from `logs/dispatch-settings` (written by `mode.sh` from `settings.sh`) is Guarded for the repo; unknown or unreadable fails closed (treated as Express). `skills/dispatch/SKILL.md` states the same. `tests/express-subagents.test.sh` fails if a SKILL says otherwise.
- **Honest limit:** the inline refusal is a prompt rule, not enforcement. The enforcement is OPS-191 (not built yet): its `preflight.sh` will refuse Express when a dispatch run would breach inline. Until it lands, do not turn Express on.
- **Follow-up, option (b):** a project-level hook in `.claude/settings.json` that calls the guard for the main session with a `main` role that blocks PR reviews, `[Sentinel]` signatures and settings writes.
