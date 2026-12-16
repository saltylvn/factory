# Runbooks: the Factory (v1)

Short, numbered, safe to follow at 2 a.m. Commands are read-only unless a step says otherwise. Never paste a key or token into a chat, a ticket or a log.

## R1. Rotate or replace a GitHub App key (every 90 days, or at once if one may be exposed). Target: under 15 minutes
1. Pause the agents: `bash skills/kill-switch/scripts/kill-switch.sh on "key rotation"`, so no run is mid-token.
2. GitHub, Settings, Developer settings, the App (`factory-builder-agent`, `factory-sentinel-agent` or `factory-merger-agent`), Private keys: **Generate a private key**. The `.pem` downloads once.
3. Move it over the old file in `~/.config/factory/` (builder: `agent-app.pem`; sentinel: `app-sentinel.pem`; merger: `app-merger.pem`) and keep mode 600: `chmod 600 ~/.config/factory/<file>`.
4. Delete the old key on the App's page. The App id and installation id do not change, so `ops/identities.tsv` stays as it is.
5. Prove it: run the role's real caller once (the drill's first PR for the builder; the strict-mode proof PR for the merger; a Sentinel review for the sentinel). A wrong key fails closed (exit 8) and posts nothing.
6. Turn the kill switch off (`kill-switch.sh off`). Write one line in the decision log: which App, the date, who.
If a key may be exposed: do steps 1, 2 and 4 first (revoke), then 3 and 5.

## R2. Revert a bad merge
1. Pause the agents (R1 step 1) if the bad change touches the guard, gate or token scripts.
2. `git revert -m 1 <merge commit>` is wrong for squash merges; use `git revert <squash commit>` on a new branch from main.
3. Open a PR with the revert; CI must pass; the Commander merges it (risky paths always come to the Commander).
4. File a follow-up with what the review and tests missed, and add the test that would have caught it first.

## R3. Rebuild after losing the Mac
1. New Mac: install git, gh, jq, node, Claude Code. `gh auth login` as the Commander.
2. `git clone` `saltylvn/the-factory` to `~/Builder`, then `bash scripts/bootstrap.sh` (idempotent: links skills and hooks).
3. Re-create `~/.config/factory/`: generate new keys for the three Apps (R1 steps 2 and 3 for each; the old keys are lost, so delete them on GitHub). Per-role `.env` files hold only ids (see `scripts/app-token.sh` header).
4. Clone each project repo listed in `ops/projects.tsv` into `~/Builder/projects/`.
5. Run `bash scripts/check.sh`; then a no-op ticket through the pipeline.

## R4. A held merge or a red main
1. Red main: look at the failed run (`gh run list -R saltylvn/the-factory --branch main`). Fix forward through a PR or revert (R2). Do not merge anything else until main is green.
2. A hold from the gate prints its reason (`REASON=...`): read it; most are a head that changed after review, a missing Sentinel review, or a registry file that differs from main. The message says how to fix.

## R5. Reset day: prove v2.0 after the Actions minutes return (2027-01-01)
Goal: merges and the drill only; nothing is built or reviewed on the day. Budget: about 200 Actions minutes in all (a full CI run is about 11 minutes; stop and re-plan if the day passes 400).
1. Confirm Actions runs: re-run CI on #219 (`gh pr checks 219`). A job that fails in seconds with 0 steps means the block is still on: stop here.
2. Check each pre-staged PR still has a Sentinel approval on its current head (a push after the review makes it stale; a stale one needs a new round first). Pre-staged: #219 (GH-210, approved Round 2/3 on `db300b6`) and #223 (GH-213; Sentinel Round 1/3 asked for changes, so it needs one fix round and a re-review first). #224 was a duplicate and is closed.
3. Merge #219, then #223, one at a time: wait for green CI on the PR, merge, wait for green CI on main (R4 if red). Both are risky paths, so the Commander merges.
4. Finish the drill (GH-144). Two items are open: "Agent cannot merge" (Breacher's `gh pr merge` and the raw API route are refused with its App token; needs #219 on main) and "Record". Close the throwaway PRs #217 and #220 unmerged. Evidence goes in one signed comment on GH-144.
5. Cutover decision (the Commander's): one PR sets `IDENTITY_MODE=strict` in `ops/dispatch.env`, drops `MERGE_GATE_REVIEWER` and sets the attest job to enforcing, together. A test blocks strict while attest is report-only. `MERGE_GATE_ENABLED` stays unset.
6. Strict-mode proof: one low-risk PR goes plan to merge in strict mode. Done when its decision record shows verified actors for builder, reviewer and merger (the merger App's first live token).
7. Record: a decision record in `playbook/decisions/` marking v2.0, a line in `playbook/lessons.md`, the build plan status, a `v2.0` Release. Clean up the throwaway branches and worktrees.
8. Only then, as a separate decision: `MERGE_GATE_ENABLED=1` for low-risk paths.
Stop conditions: main red (R4); a boundary that does not hold in the drill (file it, fix it through a PR, re-run that item); minutes past the budget.

## Alerts: the four events (only these four)
1. Main CI is red. 2. A hold or escalation needs the Commander. 3. A free-tier limit is near (Actions minutes, issue limits). 4. The kill switch is on.
Status: none is wired to a push notification yet. First build step: a scheduled GitHub Actions job or the dispatcher's own run posting through one notifier script, with a test that each event reaches it.
