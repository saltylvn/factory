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

board="$( { k GH-1 Backlog agent-ok,feature
            k GH-2 Backlog agent-ok,human
            k GH-3 Backlog Feature
            k GH-4 Todo agent-ok
            k GH-5 Backlog agent-ok
            k GH-6 'In Review' agent-ok; } | arr)"

test_one_qualifies()       { out="$(run "$board" GH-1)"; t [ "$(approved <<<"$out")" = "GH-1" ]; t [ "$(skipped <<<"$out")" = "" ]; }
test_human_skipped()       { out="$(run "$board" GH-2)"; t [ "$(approved <<<"$out")" = "" ]; t [ "$(skipped <<<"$out")" = "GH-2:human" ]; }
test_no_agent_ok_skipped() { t [ "$(run "$board" GH-3 | skipped)" = "GH-3:no-agent-ok" ]; }
test_not_backlog_skipped() { t [ "$(run "$board" GH-4 GH-6 | skipped)" = "GH-4:not-backlog,GH-6:not-backlog" ]; }
test_unknown_not_found()   { t [ "$(run "$board" GH-99 | skipped)" = "GH-99:not-found" ]; }
test_several_ids()         { out="$(run "$board" GH-1 GH-2 GH-5 GH-99)"; t [ "$(approved <<<"$out")" = "GH-1,GH-5" ]; t [ "$(skipped <<<"$out")" = "GH-2:human,GH-99:not-found" ]; }
test_duplicate_ids_once()  { t [ "$(run "$board" GH-1 GH-1 | approved)" = "GH-1" ]; }
test_all_picks_qualifying() { out="$(run "$board" all)"; t [ "$(approved <<<"$out")" = "GH-1,GH-5" ]; t [ "$(skipped <<<"$out")" = "GH-2:human,GH-3:no-agent-ok" ]; }
test_all_empty_board()     { t [ "$(run '[]' all)" = '{"approve":[],"skip":[]}' ]; }
# Running it twice changes nothing new: after approval the ticket is in Todo.
test_idempotent()          { t [ "$(run "$(k GH-1 Todo agent-ok | arr)" GH-1 | skipped)" = "GH-1:not-backlog" ]; }
test_human_beats_missing_agent_ok() { t [ "$(run "$(k GH-7 Backlog human | arr)" GH-7 | skipped)" = "GH-7:human" ]; }

# Fail closed (exit 2)
test_bad_arg_id()      { t [ "$(code "$board" 'GH-1; rm')" -eq 2 ]; }
test_lowercase_id()    { t [ "$(code "$board" ops-1)" -eq 2 ]; }
test_no_args()         { t [ "$(code "$board")" -eq 2 ]; }
test_all_mixed()       { t [ "$(code "$board" all GH-1)" -eq 2 ]; }
test_empty_input()     { t [ "$(code '' GH-1)" -eq 2 ]; }
test_bad_json()        { t [ "$(code 'nope' GH-1)" -eq 2 ]; }
test_not_array()       { t [ "$(code '{"id":"GH-1"}' GH-1)" -eq 2 ]; }
test_bad_ticket_id()   { t [ "$(code '[{"id":"x; rm","state":"Backlog","labels":["agent-ok"]}]' all)" -eq 2 ]; }
test_labels_not_array() { t [ "$(code '[{"id":"GH-1","state":"Backlog","labels":"agent-ok"}]' GH-1)" -eq 2 ]; }
test_missing_state()   { t [ "$(code '[{"id":"GH-1","labels":["agent-ok"]}]' GH-1)" -eq 2 ]; }

# Scope revision (OPS-140): Step 3 records the approved criteria hash in the exact comment, none when missing.
skill="$here/skills/approve/SKILL.md"
test_skill_comment_has_scope() { t grep -qF 'Human approval via /approve. scope=<hash>' "$skill"
  t grep -qF 'skills/approve/scripts/scope-hash.sh --json' "$skill"; t grep -qF 'scope=none' "$skill"
  t grep -qE 'scope=[0-9a-f]{32}`' "$skill"; t grep -qF 'never record `none` for them' "$skill"
  # The ticket JSON goes from `show` straight into scope-hash.sh: untrusted description text is never copied into a command.
  t grep -qF 'queue-github.sh show' "$skill"; t grep -qF 'Never retype the description' "$skill"
  ! grep -qF 'SCOPE_JSON' "$skill" || t false; ! grep -qF 'SCOPE_DESCRIPTION_END' "$skill" || t false
  # Still asserted here for the dispatch skill (Sentinel Round 2, OPS-140); the dispatch switch owns those lines.
  t grep -qF 'Never put a raw description in a command' "$here/skills/dispatch/SKILL.md"
  # Dispatch has no heredoc for descriptions any more: queue-github.sh pipes them into auto-approve.sh.
  t grep -qF 'queue-github.sh tickets backlog' "$here/skills/dispatch/SKILL.md"; t grep -qF '| bash ~/Builder/skills/dispatch/scripts/auto-approve.sh' "$here/skills/dispatch/SKILL.md"; }

# The switch to GitHub: approval is the writer's `comment` then `move ... todo`, in that order (a Todo ticket never lacks
# its approval record; both writes are idempotent, so a retry repeats nothing), and no Linear tool or id is left.
test_skill_uses_the_writer() {
  t grep -qF 'queue-github-write.sh comment GH-' "$skill"; t grep -qF 'queue-github-write.sh move GH-' "$skill"
  t grep -qE 'move GH-[0-9N]+ todo' "$skill"
  local c m; c="$(grep -n 'queue-github-write.sh comment' "$skill" | head -1 | cut -d: -f1)"; m="$(grep -n 'queue-github-write.sh move' "$skill" | head -1 | cut -d: -f1)"
  t [ -n "$c" ]; t [ -n "$m" ]; t [ "$c" -lt "$m" ]; }
test_skill_has_no_linear() {
  ! grep -qE 'mcp__8f1e[b]f74|list_[i]ssues|get_[i]ssue|save_[i]ssue|save_[c]omment|save_[d]ocument|1efec[5]75|OPS-[0-9N]|SLTY-' "$skill" || t false
  t grep -qF 'queue: write' "$skill"; t grep -qF 'agent-comms.md' "$skill"; t grep -qF 'kill-switch.sh check' "$skill"; }
# Never in the skill: a tool or command that merges, closes or pushes.
test_skill_blocks_dangerous_tools() { t grep -qE '^disallowed-tools:.*Bash\(gh pr merge:\*\)' "$skill"; t grep -qE '^disallowed-tools:.*Bash\(git push:\*\)' "$skill"; }

# AC4 (OPS-140): accountability.md documents the approved scope revision.
acc="$here/playbook/patterns/accountability.md"
test_accountability_scope_section() { t grep -qx '## Approved scope revision' "$acc"; t grep -qF '32 hex' "$acc"
  t grep -qF 'whole description minus the Readiness block' "$acc"; t grep -qF '**holds**' "$acc"; }

for f in $(declare -F | awk '/ test_/{print $3}'); do "$f"; done
echo "approve: $pass passed, $fail failed"; [ "$fail" -eq 0 ]
