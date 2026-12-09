#!/usr/bin/env bash
# Tests for skills/approve/scripts/approve-check.sh (the /approve gate). Usage: bash tests/approve.test.sh
set -euo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
ac="$here/skills/approve/scripts/approve-check.sh"
pass=0; fail=0
t() { if "$@"; then pass=$((pass+1)); else echo "  FAIL: ${FUNCNAME[1]:-}: $*"; fail=$((fail+1)); fi; }
# k <id> <state> <labels csv>
k() { jq -cn --arg id "$1" --arg s "$2" --arg l "$3" '{id:$id, state:$s, labels:($l | split(",") | map(select(. != "")))}'; }
arr() { jq -cs .; }
run() { local in="$1"; shift; bash "$ac" "$@" <<<"$in" | jq -c .; }
code() { local in="$1"; shift; set +e; bash "$ac" "$@" <<<"$in" >/dev/null 2>&1; c=$?; set -e; echo "$c"; }
approved() { jq -r '.approve | join(",")'; }
skipped() { jq -r '[.skip[] | "\(.id):\(.reason)"] | join(",")'; }

board="$( { k OPS-1 Backlog agent-ok,Feature
            k OPS-2 Backlog agent-ok,human
            k OPS-3 Backlog Feature
            k OPS-4 Todo agent-ok
            k OPS-5 Backlog agent-ok
            k OPS-6 'In Review' agent-ok; } | arr)"

test_one_qualifies()       { out="$(run "$board" OPS-1)"; t [ "$(approved <<<"$out")" = "OPS-1" ]; t [ "$(skipped <<<"$out")" = "" ]; }
test_human_skipped()       { out="$(run "$board" OPS-2)"; t [ "$(approved <<<"$out")" = "" ]; t [ "$(skipped <<<"$out")" = "OPS-2:human" ]; }
test_no_agent_ok_skipped() { t [ "$(run "$board" OPS-3 | skipped)" = "OPS-3:no-agent-ok" ]; }
test_not_backlog_skipped() { t [ "$(run "$board" OPS-4 OPS-6 | skipped)" = "OPS-4:not-backlog,OPS-6:not-backlog" ]; }
test_unknown_not_found()   { t [ "$(run "$board" OPS-99 | skipped)" = "OPS-99:not-found" ]; }
test_several_ids()         { out="$(run "$board" OPS-1 OPS-2 OPS-5 OPS-99)"; t [ "$(approved <<<"$out")" = "OPS-1,OPS-5" ]; t [ "$(skipped <<<"$out")" = "OPS-2:human,OPS-99:not-found" ]; }
test_duplicate_ids_once()  { t [ "$(run "$board" OPS-1 OPS-1 | approved)" = "OPS-1" ]; }
test_all_picks_qualifying() { out="$(run "$board" all)"; t [ "$(approved <<<"$out")" = "OPS-1,OPS-5" ]; t [ "$(skipped <<<"$out")" = "OPS-2:human,OPS-3:no-agent-ok" ]; }
test_all_empty_board()     { t [ "$(run '[]' all)" = '{"approve":[],"skip":[]}' ]; }
# Running it twice changes nothing new: after approval the ticket is in Todo.
test_idempotent()          { t [ "$(run "$(k OPS-1 Todo agent-ok | arr)" OPS-1 | skipped)" = "OPS-1:not-backlog" ]; }
test_human_beats_missing_agent_ok() { t [ "$(run "$(k OPS-7 Backlog human | arr)" OPS-7 | skipped)" = "OPS-7:human" ]; }

# Fail closed (exit 2)
test_bad_arg_id()      { t [ "$(code "$board" 'OPS-1; rm')" -eq 2 ]; }
test_lowercase_id()    { t [ "$(code "$board" ops-1)" -eq 2 ]; }
test_no_args()         { t [ "$(code "$board")" -eq 2 ]; }
test_all_mixed()       { t [ "$(code "$board" all OPS-1)" -eq 2 ]; }
test_empty_input()     { t [ "$(code '' OPS-1)" -eq 2 ]; }
test_bad_json()        { t [ "$(code 'nope' OPS-1)" -eq 2 ]; }
test_not_array()       { t [ "$(code '{"id":"OPS-1"}' OPS-1)" -eq 2 ]; }
test_bad_ticket_id()   { t [ "$(code '[{"id":"x; rm","state":"Backlog","labels":["agent-ok"]}]' all)" -eq 2 ]; }
test_labels_not_array() { t [ "$(code '[{"id":"OPS-1","state":"Backlog","labels":"agent-ok"}]' OPS-1)" -eq 2 ]; }
test_missing_state()   { t [ "$(code '[{"id":"OPS-1","labels":["agent-ok"]}]' OPS-1)" -eq 2 ]; }

# Scope revision (OPS-140): Step 3 records the approved criteria hash in the exact comment, none when missing.
skill="$here/skills/approve/SKILL.md"
test_skill_comment_has_scope() { t grep -qF 'Comment exactly: `[Commander] Human approval via /approve. scope=<hash>`' "$skill"
  t grep -qF 'skills/approve/scripts/scope-hash.sh --json' "$skill"; t grep -qF 'scope=none' "$skill"
  t grep -qE 'scope=[0-9a-f]{32}`' "$skill"; t grep -qF 'never record `none` for them' "$skill"
  # Untrusted description never sits raw in a fixed-marker heredoc (Sentinel Round 1, OPS-140).
  t grep -qF "<<'SCOPE_JSON'" "$skill"; ! grep -qF 'SCOPE_DESCRIPTION_END' "$skill" || t false
  # Sentinel Round 2: the description is copied as an escaped JSON string literal, never as raw text (both skills).
  t grep -qF 'Never put the raw description text in a command' "$skill"
  t grep -qF 'Never put a raw description in a command' "$here/skills/dispatch/SKILL.md"
  t grep -qF 'if the body is more than one line or any line equals its marker, stop' "$here/skills/dispatch/SKILL.md"; }

# AC4 (OPS-140): accountability.md documents the approved scope revision.
acc="$here/playbook/patterns/accountability.md"
test_accountability_scope_section() { t grep -qx '## Approved scope revision' "$acc"; t grep -qF '32 hex' "$acc"
  t grep -qF 'whole description minus the Readiness block' "$acc"; t grep -qF '**holds**' "$acc"; }

for f in $(declare -F | awk '/ test_/{print $3}'); do "$f"; done
echo "approve: $pass passed, $fail failed"; [ "$fail" -eq 0 ]
