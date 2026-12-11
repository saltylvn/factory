#!/usr/bin/env bash
# Merge gate (OPS-88): in Express, a PR merges only when this script proves every check below passes (the five numbered ones, plus identity and attest). No agent judges it.
# Usage:
#   merge-gate.sh <owner/repo> <pr>   stdin: {"ticket": {"id": "GH-N", "labels": [...]}}   (an old "doc" key is accepted and never read)
#   merge-gate.sh watch               the post-merge watch: main CI of every auto-merge not yet seen green or red
# Checks, every time, in this order (the first failure is the REASON):
#   1 ci        CI green on the head commit (gh statusCheckRollup: non-empty, all SUCCESS/NEUTRAL/SKIPPED)
#   2 sentinel  of the reviews by MERGE_GATE_REVIEWER (ops/dispatch.env; empty -> hold) in state COMMENTED or
#               APPROVED whose body STARTS with "[Sentinel] Round N/3 · <verdict>", the latest one on the head commit
#               (commit.oid == headRefOid) is APPROVE, so a newer push voids it; no author's latest native review
#               is CHANGES_REQUESTED
#   3 labels    ticket has agent-ok and not human; the PR has no customer-facing label; the PR body closes the ticket
#   (0) OPS-238: ops/dispatch.env is read by settings-main.sh from the remote default branch (saltylvn/the-factory main
#               on GitHub, fixed in the helper), never the local HEAD or the working copy: no local commit, branch,
#               detached HEAD, amend or replace ref can switch the gate on. OPS-192 tamper alarm: a working copy that
#               differs from the local HEAD holds REASON=settings-dirty before check 1. No git checkout or commit, an
#               unreachable remote, a missing remote file or content that does not match its sha/size holds
#               REASON=settings-unreadable. Fail closed.
#   (0) PR #138 finding: the Factory settings (mode, per-repo setting) are NOT taken from the caller. A "doc" key in the
#               stdin JSON is still accepted (older callers send it) and is never read: a stale, local or made-up doc could
#               otherwise say express while the verified copy says guarded. The settings are ops/factory-settings.md as
#               merged on the remote main branch, read by settings-main.sh with the same checks as ops/dispatch.env
#               (verified blob; a working copy that differs from the local HEAD holds REASON=settings-dirty, an unreadable
#               copy REASON=settings-unreadable), before check 1.
#   4 settings  MERGE_GATE_ENABLED=1 in the remote copy of ops/dispatch.env (unset until OPS-165 merges); settings.sh run on the
#               verified remote copy of ops/factory-settings.md: repo is express (and MODE=express) or prototype (exempt
#               from the mode); held while logs/express-paused exists
#   5 risk      risk-check.sh <repo> <pr> [prototype] exits 0, and the head is unchanged after it
# All pass -> gh pr merge --squash --match-head-commit <head> (a push after the checks makes the merge fail),
#   body "Merged-by: merge-gate"; appends "<now>\t[Overwatch] Auto-merged <repo>#<n>" to logs/dispatch.log
#   (budget.sh and metrics.sh skip that line), records it in logs/merge-gate.tsv; ticket -> Done.
# Output: "GATE=merge|hold|skip REASON=<...>", "DETAIL=<...>", then last "ACTIONS=<json>": the queue changes for
#   dispatch to apply, [{id, state, comment}] (never queue writes from here). A hold moves the ticket to Needs
#   Commander once per head commit and reason (logs/merge-gate.tsv); a repeat prints ACTIONS=[].
# Fail closed: anything missing or unreadable is a hold on the check that needed it (bad stdin/args: REASON=input).
# Strict identity (SLTY-179): the registry (ops/identities.tsv, identity.sh, verify-actors.sh) must be byte-identical to
#   main's (trust-check.sh, REASON=identity:registry), the Breacher and Sentinel user ids must be real issued ids (1 or
#   more, never 0), and the latest Sentinel verdict on the head by the registry's Sentinel id must be APPROVE: an empty
#   or foreign review list holds (REASON=identity:review).
# Idempotent: a merged or closed PR prints GATE=skip and changes nothing.
# Watch prints "WATCH=green|red|pending|error REPO= PR= SHA=" per auto-merge. Red: writes logs/express-paused (the
#   settings doc has no write path yet, so this is the flag), prints FLAG=express-paused and the exact REVERT=
#   command, and moves the ticket to Needs Commander. It never reverts. Pending/error are retried next run. The flag
#   is written before the "watched" row, so a failed flag write is retried. A malformed record or flag error -> exit 2.
# logs/merge-gate.tsv not readable and writable -> exit 2 (gate: GATE=hold REASON=state), nothing merged.
# Exit: 0 merge/skip/watch · 1 hold · 2 bad input or state · 3 kill switch.
# Root (OPS-238): the checkout this script lives in (<root>/skills/dispatch/scripts/), never FACTORY_ROOT, except
#   under FACTORY_TEST=1 (tests). The child scripts get the same root (FACTORY_ROOT is exported).
# Env: DISPATCH_LOG (default <root>/logs/dispatch.log), DISPATCH_NOW (tests), FACTORY_TEST=1 + FACTORY_ROOT (tests).
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"; root="$(cd "$here/../../.." && pwd -P)"
if [ "${FACTORY_TEST:-0}" = 1 ] && [ -n "${FACTORY_ROOT:-}" ]; then root="$FACTORY_ROOT"; fi
export FACTORY_ROOT="$root"
log="${DISPATCH_LOG:-$root/logs/dispatch.log}"; dir="$(dirname "$log")"
state="$dir/merge-gate.tsv"; pause="$dir/express-paused"
now="${DISPATCH_NOW:-$(date +%Y-%m-%dT%H:%M:%S%z)}"
RE_REPO='^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$'; RE_SHA='^[0-9a-f]{40}$'

# OPS-178: one decision record per merge, hold and watch outcome (decision.sh emit). A failure to record is
# reported on stderr and never changes the gate's verdict. Only emits when the facts are complete (a hold before
# the head commit is known has no key).
emit() { # emit <facts-json>
  local sha; sha="$(git -C "$root" rev-parse HEAD 2>/dev/null || true)"; [[ "$sha" =~ $RE_SHA ]] || sha=0000000000000000000000000000000000000000
  jq -c --arg f "$sha" --arg at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" '. + {factorySha: $f, at: $at, by: "merge-gate"}' <<<"$1" \
    | bash "$here/decision.sh" emit 2>&1 >/dev/null | { grep -v 'key already logged' || true; } | sed 's/^/merge-gate.sh: decision record: /' >&2 || true
}
facts() { # facts <kind> <decision> <repo> <pr> <head> <mergeSha|-> <ticket> [extra-json]
  jq -cn --arg k "$1" --arg d "$2" --arg r "$3" --arg p "$4" --arg h "$5" --arg m "$6" --arg t "$7" --argjson x "${8:-{\}}" '
    {kind: $k, decision: $d, subject: {ticket: $t, repo: $r, pr: ($p | tonumber), headSha: $h, mergeSha: (if $m == "-" then null else $m end)},
     scope: {hash: null, approvedHash: null}, evidence: {ticketUrl: null, prUrl: "https://github.com/\($r)/pull/\($p)", reviewUrl: null, ciRunUrl: null, approvalUrl: null}} + $x'
}

done_() { printf 'ACTIONS=%s\n' "${1:-[]}"; exit "$2"; }
# OPS-171: every escalation ends with "Suggested reason: <slug>". The slug is checked by reason.sh (the list in
# playbook/patterns/accountability.md), so a renamed or unknown slug fails loudly instead of reaching the Commander.
suggest() { # suggest <OPS-N> <slug>: prints the last comment line; returns 1 (nothing printed) if reason.sh rejects the slug
  local l; l="$(bash "$root/skills/reason/scripts/reason.sh" line "$1" "$2" 2>/dev/null)" || {
    echo "merge-gate.sh: reason.sh rejected slug '$2'" >&2; return 1; }
  printf 'Suggested reason: %s' "${l#\[Commander\] Reason: }"
}
action() { jq -cn --arg id "$1" --arg s "$2" --arg c "$3" '[{id: $id, state: $s, comment: $c}]'; }
if [ -e "$root/.kill-switch" ] || [ -e "$root/.stand-down" ]; then
  echo "GATE=hold REASON=kill-switch"; echo "merge-gate.sh: kill switch on" >&2; done_ '[]' 3
fi
mkdir -p "$dir"; [ -e "$state" ] || { : > "$state"; } 2>/dev/null || true
if ! { [ -f "$state" ] && [ -r "$state" ] && [ -w "$state" ]; }; then   # no dedupe or record without it: fail loudly
  echo "merge-gate.sh: $state is not a readable, writable file" >&2
  if [ "${1:-}" = watch ]; then echo "WATCH=error STATE=unreadable"; else echo "GATE=hold REASON=state"; fi
  done_ '[]' 2
fi
# OPS-238: the settings are the copy merged on the remote default branch, the only one that went through review;
# the local HEAD moves with any local commit, checkout or amend. The read is settings-main.sh (shared with
# auto-approve.sh). States: ok | dirty (OPS-192 local tamper alarm) | unreadable.
# main_read <file>: MAIN_STATE and MAIN_TEXT (the verified remote copy, empty unless ok). Any other output is unreadable.
main_read() {
  local o; o="$(bash "$here/settings-main.sh" "$root" "$1" 2>/dev/null || true)"
  MAIN_STATE="${o%%$'\n'*}"; MAIN_STATE="${MAIN_STATE#STATE=}"; MAIN_TEXT=""
  case "$MAIN_STATE" in ok) [[ "$o" != *$'\n'* ]] || MAIN_TEXT="${o#*$'\n'}" ;; dirty|unreadable) ;; *) MAIN_STATE=unreadable ;; esac
}
# load_cfg: ops/dispatch.env (KEY=VALUE lines). load_settings (PR #138 finding): ops/factory-settings.md, the Factory
# settings text that settings.sh parses; the piped "doc" is never used.
load_cfg() { main_read ops/dispatch.env; CFG_STATE="$MAIN_STATE"; CFG_TEXT="$MAIN_TEXT"; }
load_settings() { main_read ops/factory-settings.md; SET_STATE="$MAIN_STATE"; SET_TEXT="$MAIN_TEXT"; }
# cfg KEY: a KEY=VALUE line from the remote copy (never sourced); anything but a verified copy -> empty.
cfg() { [ "$CFG_STATE" = ok ] || return 0; { grep -E "^$1=" <<<"$CFG_TEXT" || true; } | tail -1 | cut -d= -f2- | tr -d '[:space:]'; }
CFG_STATE=unreadable; CFG_TEXT=""; SET_STATE=unreadable; SET_TEXT=""

# ---------- watch ----------
if [ "${1:-}" = watch ]; then
  acts='[]'; bad=0
  wl() { printf 'WATCH=%s REPO=%s PR=%s SHA=%s\n' "$1" "$repo" "$pr" "$sha"; }
  # Auto-merges with no "watched" row yet: ts merged repo pr head mergesha ticket base
  while IFS=$'\t' read -r _ _ repo pr head sha ticket base; do
    [[ "$repo" =~ $RE_REPO && "$pr" =~ ^[0-9]+$ && "$ticket" =~ ^[A-Z]+-[0-9]+$ && "$base" =~ ^[A-Za-z0-9_./-]+$ ]] \
      || { echo "WATCH=error RECORD=malformed"; echo "merge-gate.sh: malformed merge record in $state" >&2; bad=1; continue; }
    if ! [[ "$sha" =~ $RE_SHA ]]; then
      sha="$(gh pr view "$pr" --repo "$repo" --json mergeCommit 2>/dev/null | jq -r '.mergeCommit.oid // ""' 2>/dev/null || true)"
      [[ "$sha" =~ $RE_SHA ]] || { sha=-; wl error; continue; }
    fi
    runs="$(gh run list --repo "$repo" --branch "$base" --commit "$sha" --json status,conclusion 2>/dev/null)" \
      && verdict="$(jq -er 'if type != "array" then error("bad") elif length == 0 then "pending"
          elif any(.[]; .status == "completed" and (.conclusion | IN("success", "skipped", "neutral") | not)) then "red"
          elif all(.[]; .status == "completed") then "green" else "pending" end' <<<"$runs" 2>/dev/null)" \
      || { wl error; continue; }
    wl "$verdict"
    [ "$verdict" != pending ] || continue
    if [ "$verdict" = red ]; then   # OPS-171: validated before any record (decision, flag, row): a rejected slug retries next run
      sr="$(suggest "$ticket" failed-verification)" || { echo "WATCH=error REASON=slug"; bad=1; continue; }
    fi
    emit "$(facts outcome "main-ci-$verdict" "$repo" "$pr" "$head" "$sha" "$ticket" "{\"ref\": \"merge:$repo#$pr:$head\"}")"
    if [ "$verdict" = red ] && ! [ -f "$pause" ]; then   # the flag first: no "watched" row unless the gate is paused
      { printf '%s main CI red after the auto-merge of %s#%s (%s)\n' "$now" "$repo" "$pr" "$sha" > "$pause"; } 2>/dev/null \
        || { echo "WATCH=error FLAG=unwritable"; echo "merge-gate.sh: cannot write $pause; retrying next run" >&2; bad=1; continue; }
    fi
    printf '%s\twatched\t%s\t%s\t%s\t%s\t%s\n' "$now" "$repo" "$pr" "$head" "$verdict" "$ticket" >> "$state"
    [ "$verdict" = red ] || continue
    revert="git fetch origin && git switch -c revert-pr-$pr origin/$base && git revert --no-edit $sha"
    echo "FLAG=express-paused"; echo "REVERT=$revert"
    c="$(printf '%s\n' "[Overwatch] Needs Commander: $base CI is red after the auto-merge of $repo#$pr (squash $sha)." \
      "The merge gate is paused (logs/express-paused): no more auto-merges until you delete that file. Nothing was reverted." \
      "Options:" \
      "1. Set the Factory settings mode to guarded, then revert on a branch and open a PR (recommended): $revert" \
      "2. Fix forward on a new ticket, then delete logs/express-paused once $base is green." "$sr")"
    acts="$(jq -c --argjson a "$(action "$ticket" "Needs Commander" "$c")" '. + $a' <<<"$acts")"
  done < <(awk -F'\t' '$2 == "watched" { w[$3 "#" $4] = 1 } $2 == "merged" { m[NR] = $0; k[NR] = $3 "#" $4 }
                       END { for (i = 1; i <= NR; i++) if ((i in m) && !(k[i] in w)) print m[i] }' "$state")
  done_ "$acts" $(( bad ? 2 : 0 ))
fi

# ---------- gate ----------
repo="${1:-}"; pr="${2:-}"
input="$(cat 2>/dev/null || true)"
if ! [[ "$repo" =~ $RE_REPO && "$pr" =~ ^[0-9]+$ ]] || ! jq -e 'type == "object"
    and (.ticket | type) == "object" and (.ticket.id | type) == "string" and (.ticket.id | test("^[A-Z]+-[0-9]+$"))
    and (.ticket.labels | type) == "array" and all(.ticket.labels[]; type == "string")' >/dev/null 2>&1 <<<"$input"; then
  echo "GATE=hold REASON=input"; echo "DETAIL=usage: merge-gate.sh <owner/repo> <pr> with {ticket: {id, labels}} on stdin"
  echo "merge-gate.sh: bad arguments or stdin" >&2; done_ '[]' 2
fi
ticket="$(jq -r .ticket.id <<<"$input")"
head="-"

hold() { # hold <check> <detail>: no merge; Needs Commander once per head commit and check
  local c a='[]' sr
  echo "GATE=hold REASON=$1"; echo "DETAIL=$2"
  # OPS-171: ci, sentinel (missing, stale, edited or negative approval), a refused merge, identity and attest are failed verification;
  # risk, labels and settings holds are deliberate approval. The line is validated by reason.sh BEFORE any record:
  # a rejected slug exits 2 with no state row, decision record or comment, so the next run retries this hold.
  case "$1" in ci|sentinel|merge|identity*|attest*) sr="failed-verification" ;; *) sr="deliberate-approval" ;; esac
  sr="$(suggest "$ticket" "$sr")" || done_ '[]' 2
  if [[ "$head" =~ $RE_SHA ]]; then
    emit "$(facts merge held "$repo" "$pr" "$head" - "$ticket" "{\"holdReason\": \"$1\"}")"
  fi
  if ! awk -F'\t' -v r="$repo" -v p="$pr" -v h="$head" -v c="$1" \
      '$2 == "hold" && $3 == r && $4 == p && $5 == h && $6 == c { f = 1 } END { exit !f }' "$state"; then
    printf '%s\thold\t%s\t%s\t%s\t%s\t%s\n' "$now" "$repo" "$pr" "$head" "$1" "$ticket" >> "$state"
    c="$(printf '%s\n' "[Overwatch] Needs Commander: merge gate held $repo#$pr: $1 ($2)." "Options:" \
      "1. Fix it on the PR branch; the gate checks again on the next dispatch run (recommended)." \
      "2. Review and merge it yourself." "$sr")"
    a="$(action "$ticket" "Needs Commander" "$c")"
  fi
  done_ "$a" 1
}

pj="$(gh pr view "$pr" --repo "$repo" --json state,headRefOid,baseRefName,body,labels,reviews,statusCheckRollup,additions,deletions 2>/dev/null)" \
  || hold ci "could not read the PR from GitHub"
jq -e --arg re "$RE_SHA" 'type == "object" and (.state | type) == "string" and (.headRefOid | type) == "string"
  and (.headRefOid | test($re)) and (.baseRefName | type) == "string" and (.body | type) == "string" and (.labels | type) == "array"
  and (.reviews | type) == "array" and (.statusCheckRollup | type) == "array"' >/dev/null 2>&1 <<<"$pj" \
  || hold ci "malformed PR data from GitHub"
case "$(jq -r .state <<<"$pj")" in
  MERGED) echo "GATE=skip REASON=merged"; echo "DETAIL=already merged"; done_ '[]' 0 ;;
  CLOSED) echo "GATE=skip REASON=closed"; echo "DETAIL=closed without merging"; done_ '[]' 0 ;;
  OPEN) ;;
  *) hold ci "unknown PR state" ;;
esac
head="$(jq -r .headRefOid <<<"$pj")"; base="$(jq -r .baseRefName <<<"$pj")"
[[ "$base" =~ ^[A-Za-z0-9_./-]+$ ]] || hold ci "unexpected base branch name"
load_cfg
[ "$CFG_STATE" != dirty ] || hold settings-dirty "ops/dispatch.env on disk differs from the local HEAD (OPS-192): restore it; the gate reads only the copy merged on main"
[ "$CFG_STATE" != unreadable ] || hold settings-unreadable "ops/dispatch.env could not be read and verified from the remote main branch, or the main checkout is not a git checkout (OPS-238)"
load_settings
[ "$SET_STATE" != dirty ] || hold settings-dirty "ops/factory-settings.md on disk differs from the local HEAD (OPS-192): restore it; the gate reads only the copy merged on main, never the doc piped in"
[ "$SET_STATE" != unreadable ] || hold settings-unreadable "ops/factory-settings.md could not be read and verified from the remote main branch, or the main checkout is not a git checkout (PR #138 finding)"

# 1. CI green on the head commit
ci="$(jq -r '[.statusCheckRollup[] | (.conclusion // .state // "")] as $c
  | if ($c | length) == 0 then "none" elif all($c[]; IN("SUCCESS", "NEUTRAL", "SKIPPED")) then "green" else "not green" end' <<<"$pj")"
[ "$ci" = green ] || hold ci "CI is $ci on ${head:0:7}"

# 2. Sentinel APPROVE on the head commit. Only reviews by MERGE_GATE_REVIEWER (ops/dispatch.env), state COMMENTED
#    or APPROVED, whose body STARTS with the verdict line; the latest one on the head wins. Any author whose
#    latest native review is CHANGES_REQUESTED holds too. Editing keeps submittedAt and commit.oid, so any such
#    verdict review on the head with includesCreatedEdit true or missing holds (approval:edited).
# SLTY-179: IDENTITY_MODE (ops/dispatch.env, read from main): legacy = the shared account still works (the reviewer is
# MERGE_GATE_REVIEWER); anything else, and missing, is strict (fail closed): the reviewer is the registry's sentinel
# github_login, and check 2b below trusts GitHub user ids, never a login or a signature.
idmode="$(cfg IDENTITY_MODE)"; [ "$idmode" = legacy ] || idmode=strict
reg() { bash "$root/scripts/identity.sh" get "$1" "$2" 2>/dev/null || true; }   # <role> <field>: the registry value or empty
if [ "$idmode" = strict ]; then
  # The registry and the scripts that read it must be the copies merged on main (trust-check.sh, OPS-236): a local
  # edit to ops/identities.tsv could otherwise name any account as Sentinel or Breacher. Fail closed.
  # Run it with a fixed PATH and no GH_*/token/proxy/CA variables (as app-token.sh does): trust-check.sh finds gh on the PATH it
  # inherits, so a shim or a GH_HOST in the caller's environment could make it pass (Sentinel's #109 audit, low).
  ( PATH=/usr/bin:/bin:/usr/sbin:/sbin:/usr/local/bin:/opt/homebrew/bin; export PATH
    for v in $(compgen -e GH_) GITHUB_TOKEN GITHUB_ENTERPRISE_TOKEN HTTPS_PROXY https_proxy HTTP_PROXY http_proxy ALL_PROXY all_proxy NO_PROXY no_proxy \
             SSL_CERT_FILE SSL_CERT_DIR CURL_CA_BUNDLE REQUESTS_CA_BUNDLE CURL_HOME XDG_CONFIG_HOME XDG_CONFIG_DIRS XDG_DATA_HOME; do unset "$v"; done
    exec bash "$root/scripts/trust-check.sh" "$root/ops/identities.tsv" "$root/scripts/identity.sh" "$root/scripts/verify-actors.sh" ) >/dev/null 2>&1 \
    || hold identity:registry "ops/identities.tsv, identity.sh or verify-actors.sh differs from main (or main is unreadable); strict mode trusts only the merged registry. If your checkout is behind main, run: git -C $root pull --ff-only"
  reviewer="$(reg sentinel github_login)"
  [[ "$reviewer" =~ ^[A-Za-z0-9][A-Za-z0-9-]*(\[bot\])?$ ]] \
    || hold identity:review "the registry has no github_login for sentinel (ops/identities.tsv); strict mode trusts only issued ids"
else
  reviewer="$(cfg MERGE_GATE_REVIEWER)"
  [[ "$reviewer" =~ ^[A-Za-z0-9-]+$ ]] || hold sentinel "MERGE_GATE_REVIEWER is not set in ops/dispatch.env"
fi
reviewer="${reviewer%\[bot\]}"
cr="$(jq -r '[.reviews[] | select(.state | IN("APPROVED", "CHANGES_REQUESTED", "DISMISSED"))
  | {a: (.author.login // "?"), s: .state, at: (.submittedAt // "")}] | group_by(.a) | map(sort_by(.at) | last)
  | map(select(.s == "CHANGES_REQUESTED") | .a) | join(",")' <<<"$pj" 2>/dev/null)" || hold sentinel "could not read the reviews"
[ -z "$cr" ] || hold sentinel "changes requested on GitHub by $cr"
# gh prints an App as "app/<slug>" or "<slug>", the REST API as "<slug>[bot]": compare the bare slug.
sv="$(jq -r --arg who "$reviewer" --arg h "$head" '
  def nl: (. // "") | sub("^app/"; "") | sub("\\[bot\\]$"; "");
  [.reviews[] | select((.author.login | nl) == ($who | nl) and (.state | IN("COMMENTED", "APPROVED")) and (.body | type) == "string")
   | (.body | capture("\\A\\[Sentinel\\] Round [1-3]/3 · (?<v>APPROVE|CHANGES|ESCALATE)(?=\\r?\\n|\\z)")) as $m
   | {v: $m.v, at: (.submittedAt // ""), c: (.commit.oid // ""), e: (.includesCreatedEdit != false)}] as $all
  | ([$all[] | select(.c == $h)] | sort_by(.at) | last) as $onhead | ($all | sort_by(.at) | last) as $latest
  | if any($all[]; .c == $h and .e) then "EDITED \($h)"
    elif $onhead != null then "\($onhead.v) \($h)"
    elif $latest != null then "STALE \(if $latest.c == "" then "-" else $latest.c end)" else "none -" end' <<<"$pj" 2>/dev/null)" \
  || hold sentinel "could not read the reviews"
read -r verdict on <<<"$sv"
case "$verdict" in
  APPROVE) ;;
  EDITED) hold sentinel "approval:edited: a Sentinel verdict review on the head was edited after posting (or its edit flag is missing)" ;;
  none) hold sentinel "no Sentinel verdict from $reviewer on the PR" ;;
  STALE) hold sentinel "the latest Sentinel verdict is on ${on:0:7}, head is ${head:0:7}" ;;
  *) hold sentinel "latest Sentinel verdict on the head is $verdict" ;;
esac

# 2b. identity (strict only; legacy keeps the shared account working and is named in the merge detail). The Breacher App
#     opened the PR and every "[Sentinel] Round" review was posted by the Sentinel App, by GitHub user id (verify-actors.sh,
#     SLTY-182): a recycled login or a signed look-alike from another account holds. The Commander merging by hand is
#     outside this gate.
if [ "$idmode" = strict ]; then
  want_b="$(reg breacher github_user_id)"
  [[ "$want_b" =~ ^[1-9][0-9]*$ ]] || hold identity:author "the registry has no github_user_id for breacher (ops/identities.tsv)"
  want_s="$(reg sentinel github_user_id)"   # 0 or empty is never an issued id (a missing .user.id reads as 0)
  [[ "$want_s" =~ ^[1-9][0-9]*$ ]] || hold identity:review "the registry has no github_user_id for sentinel (ops/identities.tsv)"
  prj="$(gh api "repos/$repo/pulls/$pr" 2>/dev/null)" || hold identity:author "could not read the PR author from GitHub"
  got_b="$(jq -r '.user.id // 0' <<<"$prj" 2>/dev/null || echo 0)"
  [ "$got_b" = "$want_b" ] || hold identity:author "PR #$pr was not opened by the Breacher App (author id $got_b, the registry says $want_b)"
  rvj="$(gh api --paginate "repos/$repo/pulls/$pr/reviews" 2>/dev/null | jq -s 'add // []' 2>/dev/null)" \
    || hold identity:review "could not read the review authors from GitHub"
  vin="$(jq -cn --arg t "$ticket" --argjson rv "$rvj" '{ticket: $t, github: [$rv[] | select((.body // "") | startswith("[Sentinel] Round"))
    | {kind: "review", login: (.user.login // ""), id: (.user.id // null), body: .body, createdAt: (.submitted_at // null)}]}' 2>/dev/null)" \
    || hold identity:review "malformed review data from GitHub"
  vrc=0; vout="$(printf '%s' "$vin" | IDENTITY_MODE=strict bash "$root/scripts/verify-actors.sh" 2>/dev/null)" || vrc=$?
  case "$vrc" in
    0) ;;
    1) claim="$({ grep -m1 '^IDENTITY=mismatch' <<<"$vout" || true; } | sed -n 's/.*CLAIM=\([a-z-]*\).*/\1/p')"
       hold "identity:${claim:-review}" "a signed claim was not made by the actor id the registry issued for it" ;;
    *) hold identity:verifier "the actor verifier failed (exit $vrc): registry or input unreadable" ;;
  esac
  # Fail closed (found by Sentinel on #106): the verifier passes an empty claim list, so check 2's login match alone
  # could merge when the REST list is empty. Require the latest Sentinel verdict on the head, by the registry's
  # Sentinel user id, to be APPROVE.
  sid_v="$(jq -r --arg s "$want_s" --arg h "$head" '[.[] | select((.user.id // 0 | tostring) == $s and .commit_id == $h
      and (.state | IN("COMMENTED", "APPROVED")) and (.body | type) == "string")
    | (.body | capture("\\A\\[Sentinel\\] Round [1-3]/3 · (?<v>APPROVE|CHANGES|ESCALATE)(?=\\r?\\n|\\z)")) as $m
    | {v: $m.v, at: (.submitted_at // "")}] | sort_by(.at) | last | .v // "none"' <<<"$rvj" 2>/dev/null)" \
    || hold identity:review "malformed review data from GitHub"
  [ "$sid_v" = APPROVE ] \
    || hold identity:review "no Sentinel APPROVE on ${head:0:7} by the registry's Sentinel id $want_s (latest by that id: $sid_v)"
fi

# 2c. attest (SLTY-183): the GitHub-side check run factory-attest from the Attest workflow succeeded on the head. A check
#     run made through the API has no workflowName, so it cannot stand in for the workflow. (A PR that edits the workflow
#     is held by risk: .github/* is a risky path.)
jq -e '[.statusCheckRollup[] | select(.__typename == "CheckRun" and .name == "factory-attest" and .workflowName == "Attest"
  and .status == "COMPLETED" and .conclusion == "SUCCESS")] | length > 0' >/dev/null 2>&1 <<<"$pj" \
  || hold attest:missing "no successful factory-attest check run from the Attest workflow on ${head:0:7}"

# 3. labels
jq -e '.ticket.labels | index("agent-ok") != null' >/dev/null <<<"$input" || hold labels "ticket is not agent-ok"
jq -e '.ticket.labels | index("human") == null' >/dev/null <<<"$input" || hold labels "ticket is labeled human"
jq -e '[.labels[] | (.name // "")] | index("customer-facing") == null' >/dev/null <<<"$pj" || hold labels "PR is labeled customer-facing"
jq -e --arg t "$ticket" '.body | test("(?i)\\bcloses\\s+" + $t + "\\b")' >/dev/null 2>&1 <<<"$pj" \
  || hold labels "PR body does not close $ticket"

# 4. settings (the gate stays off until MERGE_GATE_ENABLED=1: OPS-165 must merge first)
[ "$(cfg MERGE_GATE_ENABLED)" = 1 ] || hold settings "merge gate disabled: MERGE_GATE_ENABLED=1 is not set in ops/dispatch.env (not before OPS-165 merges)"
[ ! -e "$pause" ] || hold settings "express paused after a red main CI (delete logs/express-paused to resume)"
# The settings text is the verified remote copy of ops/factory-settings.md (load_settings above), never the piped "doc".
settings="$(printf '%s\n' "$SET_TEXT" | bash "$here/settings.sh" 2>/dev/null)" || hold settings "settings.sh failed"
mode="$({ grep -E '^MODE=' <<<"$settings" || true; } | head -1 | cut -d= -f2)"
lc_repo="$(tr '[:upper:]' '[:lower:]' <<<"$repo")"
set_="$(awk -v r="$lc_repo" '$1 == "REPO" && tolower($2) == r { s = $3 } END { print s }' <<<"$settings")"
lane=""
case "${set_:-guarded}" in
  prototype) lane=prototype ;;
  express) [ "$mode" = express ] || hold settings "repo is express but the mode is ${mode:-unreadable}" ;;
  *) hold settings "repo is ${set_:-guarded} (unlisted means guarded)" ;;
esac

# 5. risk
risk="$(bash "$here/risk-check.sh" "$repo" "$pr" ${lane:+"$lane"} 2>/dev/null)" \
  || hold risk "$({ grep -E '^REASON=' <<<"$risk" || echo "REASON=risk-check failed"; } | head -1 | cut -d= -f2-)"
# risk-check.sh read the diff in its own gh call: confirm nothing was pushed meanwhile.
h2="$(gh pr view "$pr" --repo "$repo" --json headRefOid 2>/dev/null | jq -r '.headRefOid // ""' 2>/dev/null || true)"
[ "$h2" = "$head" ] || hold risk "head moved during the checks (now ${h2:0:7})"

# Merge: --match-head-commit refuses if anything was pushed after the checks.
# SLTY-179: strict mode merges with the Merger App's token for this one call, never with the Commander's login; no token holds.
mtok=""
if [ "$idmode" = strict ]; then
  mtok="$(bash "$root/scripts/app-token.sh" merger "$repo" 2>/dev/null)" && [ -n "$mtok" ] \
    || hold merge "no Merger App token (app-token.sh merger failed); strict mode never merges as the Commander's login"
fi
margs=(pr merge "$pr" --repo "$repo" --squash --match-head-commit "$head" --body "Merged-by: merge-gate")
{ if [ -n "$mtok" ]; then GH_TOKEN="$mtok" gh "${margs[@]}"; else gh "${margs[@]}"; fi; } >/dev/null 2>&1 \
  || hold merge "gh pr merge refused (head moved, conflict or branch protection)"
msha="$(gh pr view "$pr" --repo "$repo" --json mergeCommit 2>/dev/null | jq -r '.mergeCommit.oid // ""' 2>/dev/null || true)"
[[ "$msha" =~ $RE_SHA ]] || msha="-"
printf '%s\t[Overwatch] Auto-merged %s#%s\n' "$now" "$repo" "$pr" >> "$log"
printf '%s\tmerged\t%s\t%s\t%s\t%s\t%s\t%s\n' "$now" "$repo" "$pr" "$head" "$msha" "$ticket" "$base" >> "$state"
if [[ "$msha" =~ $RE_SHA ]]; then
  lines="$(jq -r '((.additions // null) as $a | (.deletions // null) as $d | if ($a | type) == "number" and ($d | type) == "number" then $a + $d else "null" end)' <<<"$pj" 2>/dev/null || echo null)"
  # first merge in a repo: no "merged" row for it from another PR (this PR's row was just written)
  first=true; ! awk -F'\t' -v r="$repo" -v p="$pr" '$2 == "merged" && $3 == r && $4 != p { f = 1 } END { exit !f }' "$state" || first=false
  emit "$(facts merge merged "$repo" "$pr" "$head" "$msha" "$ticket" "{\"lines\": $lines, \"firstMerge\": $first}")"
fi
echo "GATE=merge REASON=all-checks"; echo "DETAIL=squash ${msha:0:7} of head ${head:0:7}${lane:+ (prototype lane)} identity=$idmode"
done_ "$(action "$ticket" Done "[Overwatch] Auto-merged $repo#$pr (squash ${msha:0:7}, head ${head:0:7}). All 5 merge-gate checks passed; $base CI is checked on the next dispatch run.")" 0
