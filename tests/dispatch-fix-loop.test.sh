#!/usr/bin/env bash
# Tests for the bounded fix loop (OPS-150): skills/dispatch/scripts/fix-ledger.sh and route.sh's fix rules.
# Usage: bash tests/dispatch-fix-loop.test.sh
set -euo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
S="$here/skills/dispatch/scripts"
root="$(mktemp -d)"; trap 'rm -rf "$root"' EXIT
pass=0; fail=0
t() { if "$@"; then pass=$((pass+1)); else echo "  FAIL: ${FUNCNAME[1]:-}: $*"; fail=$((fail+1)); fi; }
mkdir -p "$root/ops"
printf '%s\n' '# header' "$(printf 'Factory\tsaltylvn/the-factory\t.\t-\tready\t-')" > "$root/ops/projects.tsv"
L="$root/logs/fix-ledger.tsv"
NOW=2026-12-09T12:00:00Z
H1=1111111111111111111111111111111111111111; H2=2222222222222222222222222222222222222222
H3=3333333333333333333333333333333333333333; H4=4444444444444444444444444444444444444444
PRK='saltylvn/the-factory#42'
fresh() { rm -rf "$root/logs"; }
env_() { FACTORY_ROOT="$root" DISPATCH_LOG="$root/logs/dispatch.log" DISPATCH_NOW="${AT:-$NOW}" "$@"; }
fl() { env_ bash "$S/fix-ledger.sh" "$@"; }
flcode() { set +e; fl "$@" >/dev/null 2>&1; c=$?; set -e; echo "$c"; }
route() { env_ bash "$S/route.sh"; }
rcode() { set +e; env_ bash "$S/route.sh" <<<"$1" >/dev/null 2>&1; c=$?; set -e; echo "$c"; }
# ir <id> <ci> <headSha> [review body at] -> one In Review mission on PR #42.
ir() {
  local id="$1" ci="$2" sha="$3" rv='[]'; shift 3
  [ $# -gt 0 ] && rv="$(jq -cn --arg b "$1" --arg a "$2" '[{body:$b, at:$a}]')"
  jq -cn --arg id "$id" --arg ci "$ci" --arg h "$sha" --argjson r "$rv" \
    '{id:$id, state:"In Review", labels:["agent-ok"], comments:[], blockedBy:[], project:"Factory",
      pr:{ci:$ci, headAt:"2026-12-09T09:00:00Z", number:42, headSha:$h, reviews:$r}}'; }
board() { jq -cs '{missions: .}'; }
acts() { route | jq -r '.actions[] | "\(.mission) \(.agent) \(.action) \(.reason)"'; }
CH='[Sentinel] Round 1/3 · CHANGES'; CHAT=2026-12-09T10:00:00Z

# fix-ledger.sh
test_record_appends_line() {
  fresh; out="$(fl record OPS-7 "$PRK" "$H1" ci)"
  t [ "$out" = "$(printf '%s\tOPS-7\t%s\t%s\tci' "$NOW" "$PRK" "$H1")" ]
  t [ "$(cat "$L")" = "$out" ]
}
test_record_idempotent() {
  fresh; fl record OPS-7 "$PRK" "$H1" ci >/dev/null
  t [ -z "$(AT=2026-12-09T15:00:00Z fl record OPS-7 "$PRK" "$H1" ci)" ]
  t [ "$(wc -l < "$L" | tr -d ' ')" = 1 ]
  t [ "$(fl rounds "$PRK")" = 1 ]
  fl record OPS-7 "$PRK" "$H1" changes >/dev/null   # another trigger is another key
  t [ "$(fl rounds "$PRK")" = 2 ]
}
test_rounds_per_pr() {
  fresh; t [ "$(fl rounds "$PRK")" = 0 ]
  fl record OPS-7 "$PRK" "$H1" ci >/dev/null; fl record OPS-7 "$PRK" "$H2" changes >/dev/null
  fl record OPS-8 'saltylvn/the-factory#43' "$H3" ci >/dev/null
  t [ "$(fl rounds "$PRK")" = 2 ]; t [ "$(fl rounds 'saltylvn/the-factory#43')" = 1 ]
}
test_record_rejects_bad_args() {
  fresh
  t [ "$(flcode record 'x; rm' "$PRK" "$H1" ci)" = 2 ]
  t [ "$(flcode record OPS-7 saltylvn/the-factory "$H1" ci)" = 2 ]
  t [ "$(flcode record OPS-7 'saltylvn/the-factory#4x' "$H1" ci)" = 2 ]
  t [ "$(flcode record OPS-7 "$PRK" abc123 ci)" = 2 ]
  t [ "$(flcode record OPS-7 "$PRK" ABCDEF1111111111111111111111111111111111 ci)" = 2 ]
  t [ "$(flcode record OPS-7 "$PRK" "$H1" red)" = 2 ]
  t [ "$(flcode record OPS-7 "$PRK" "$H1")" = 2 ]
  t [ "$(flcode rounds 'nope')" = 2 ]
  t [ "$(flcode bogus)" = 2 ]
  t [ ! -e "$L" ]
}
test_malformed_ledger_exits_2() {
  fresh; mkdir -p "$root/logs"; printf 'garbage line\n' > "$L"
  t [ "$(flcode rounds "$PRK")" = 2 ]
  t [ "$(flcode record OPS-7 "$PRK" "$H1" ci)" = 2 ]
  t [ "$(wc -l < "$L" | tr -d ' ')" = 1 ]
  t [ "$(rcode "$(ir OPS-7 red "$H1" | board)")" = 2 ]
  # A well-formed line with a bad field (short SHA) is malformed too.
  printf '%s\tOPS-7\t%s\tabc\tci\n' "$NOW" "$PRK" > "$L"
  t [ "$(rcode "$(ir OPS-7 red "$H1" | board)")" = 2 ]
}

# route.sh fix rules
test_first_ci_red_fix() { fresh; t [ "$(ir OPS-7 red "$H1" | board | acts)" = "OPS-7 breacher fix CI red" ]; }
test_first_changes_fix() { fresh; t [ "$(ir OPS-7 green "$H1" "$CH" "$CHAT" | board | acts)" = "OPS-7 breacher fix Sentinel round 1/3: changes" ]; }
test_same_head_within_2h_nothing() {
  fresh; AT=2026-12-09T10:30:00Z fl record OPS-7 "$PRK" "$H1" ci >/dev/null
  out="$(ir OPS-7 red "$H1" | board | route)"
  t [ "$(jq -c '[.actions, .deferred] | add' <<<"$out")" = "[]" ]
  fresh; AT=2026-12-09T10:30:00Z fl record OPS-7 "$PRK" "$H1" changes >/dev/null
  t [ -z "$(ir OPS-7 green "$H1" "$CH" "$CHAT" | board | acts)" ]
}
test_same_head_after_2h_escalates_no_progress() {
  fresh; AT=2026-12-09T10:00:00Z fl record OPS-7 "$PRK" "$H1" ci >/dev/null
  t [ "$(ir OPS-7 red "$H1" | board | acts)" = "OPS-7 none escalate no-progress:1111111" ]
}
test_two_hour_window_respects_offsets() {
  # 11:30+02:00 is 09:30Z: 2.5 h before NOW -> no progress.
  fresh; AT=2026-12-09T11:30:00+0200 fl record OPS-7 "$PRK" "$H1" ci >/dev/null
  t [ "$(ir OPS-7 red "$H1" | board | acts)" = "OPS-7 none escalate no-progress:1111111" ]
  # 05:30-0500 is 10:30Z: 1.5 h before NOW -> in flight.
  fresh; AT=2026-12-09T05:30:00-0500 fl record OPS-7 "$PRK" "$H1" ci >/dev/null
  t [ -z "$(ir OPS-7 red "$H1" | board | acts)" ]
}
test_other_trigger_same_head_is_new_round() {
  # A CI fix on H1 earlier; now green CI and Sentinel CHANGES on H1 -> a different key, round 2.
  fresh; AT=2026-12-09T08:00:00Z fl record OPS-7 "$PRK" "$H1" ci >/dev/null
  t [ "$(ir OPS-7 green "$H1" "$CH" "$CHAT" | board | acts)" = "OPS-7 breacher fix Sentinel round 1/3: changes" ]
}
test_new_head_after_fix_next_round() {
  fresh; AT=2026-12-09T08:00:00Z fl record OPS-7 "$PRK" "$H1" ci >/dev/null
  t [ "$(ir OPS-7 red "$H2" | board | acts)" = "OPS-7 breacher fix CI red" ]
  AT=2026-12-09T09:00:00Z fl record OPS-7 "$PRK" "$H2" changes >/dev/null
  t [ "$(ir OPS-7 red "$H3" | board | acts)" = "OPS-7 breacher fix CI red" ]
}
test_third_round_done_escalates_fix_cap() {
  fresh
  AT=2026-12-09T07:00:00Z fl record OPS-7 "$PRK" "$H1" ci >/dev/null
  AT=2026-12-09T08:00:00Z fl record OPS-7 "$PRK" "$H2" changes >/dev/null
  AT=2026-12-09T09:00:00Z fl record OPS-7 "$PRK" "$H3" ci >/dev/null
  t [ "$(ir OPS-7 red "$H4" | board | acts)" = "OPS-7 none escalate fix-cap-3/3" ]
  t [ "$(ir OPS-7 green "$H4" "$CH" "$CHAT" | board | acts)" = "OPS-7 none escalate fix-cap-3/3" ]
  # The third round still in flight on its own head -> nothing yet.
  AT=2026-12-09T11:00:00Z fl record OPS-7 "$PRK" "$H4" ci >/dev/null
  t [ -z "$(ir OPS-7 red "$H4" | board | acts)" ]
}
test_other_pr_rounds_do_not_count() {
  fresh
  for h in "$H1" "$H2" "$H3"; do AT=2026-12-09T08:00:00Z fl record OPS-8 'saltylvn/the-factory#43' "$h" ci >/dev/null; done
  t [ "$(ir OPS-7 red "$H4" | board | acts)" = "OPS-7 breacher fix CI red" ]
}
test_sentinel_round3_unchanged() {
  fresh; t [ "$(ir OPS-7 green "$H1" '[Sentinel] Round 3/3 · CHANGES' "$CHAT" | board | acts)" = "OPS-7 none escalate round 3/3 without approval" ]
}
test_escalations_dont_use_breacher_cap() {
  fresh
  for h in "$H1" "$H2" "$H3"; do AT=2026-12-09T08:00:00Z fl record OPS-7 "$PRK" "$h" ci >/dev/null; done
  out="$( { ir OPS-7 red "$H4"; jq -cn '{id:"OPS-9", state:"Todo", labels:["agent-ok"], comments:[], blockedBy:[], project:"Factory", pr:null}'
            jq -cn '{id:"OPS-10", state:"Todo", labels:["agent-ok"], comments:[], blockedBy:[], project:"Factory", pr:null}'; } | board | route)"
  t [ "$(jq -r '[.actions[] | "\(.mission):\(.action)"] | join(" ")' <<<"$out")" = "OPS-7:escalate OPS-9:build OPS-10:build" ]
}
test_unregistered_project_escalates() {
  fresh; t [ "$(ir OPS-7 red "$H1" | jq -c '.project = "Nowhere"' | board | acts)" = "OPS-7 none escalate no-repo" ]
}
test_route_never_writes_ledger() { fresh; ir OPS-7 red "$H1" | board | route >/dev/null; t [ ! -e "$L" ]; }

# Snapshot validation
test_missing_headsha_exits_2() {
  fresh
  t [ "$(rcode "$(ir OPS-7 red "$H1" | jq -c 'del(.pr.headSha)' | board)")" = 2 ]
  t [ "$(rcode "$(ir OPS-7 red "$H1" | jq -c '.pr.headSha = "abc1234"' | board)")" = 2 ]
  t [ "$(rcode "$(ir OPS-7 green "$H1" | jq -c 'del(.pr.number)' | board)")" = 2 ]
  t [ "$(rcode "$(ir OPS-7 green "$H1" | jq -c '.pr.number = "42"' | board)")" = 2 ]
  t [ "$(rcode "$(ir OPS-7 green "$H1" | jq -c '.pr.number = 0' | board)")" = 2 ]
  t [ "$(rcode "$(ir OPS-7 green "$H1" | jq -c '.pr = null' | board)")" = 0 ]
}
test_bad_now_exits_2() { fresh; t [ "$(AT=yesterday rcode "$(ir OPS-7 red "$H1" | board)")" = 2 ]; }

# Same-run handoff (Step 4b): ROUTE_EXCLUDE / ROUTE_ONLY with the new rules
route2() { env_ env ROUTE_EXCLUDE="$1" ROUTE_ONLY="${2:-}" bash "$S/route.sh"; }
test_exclude_fix_still_honored() {
  fresh; t [ -z "$(ir OPS-7 red "$H1" | board | route2 'OPS-7:fix' | jq -r '.actions[]')" ]
}
test_second_pass_after_recorded_fix_no_refix() {
  # Pass 1 recorded and ran a fix on H1 that pushed nothing; pass 2 (review only) sees the same red head.
  fresh; fl record OPS-7 "$PRK" "$H1" ci >/dev/null
  out="$(ir OPS-7 red "$H1" | board | route2 'OPS-7:fix' review)"
  t [ "$(jq -c '[.actions, .deferred] | add' <<<"$out")" = "[]" ]
}
test_second_pass_review_after_fix_push() {
  # Pass 1 fixed CHANGES on H1 and pushed H2; green CI on H2 -> Teams + Sentinel review in pass 2.
  fresh; fl record OPS-7 "$PRK" "$H1" changes >/dev/null
  out="$(jq -c '.pr.headAt = "2026-12-09T11:00:00Z"' <<<"$(ir OPS-7 green "$H2" "$CH" "$CHAT")" | board | route2 'OPS-7:fix' review)"
  t [ "$(jq -r '[.actions[].action] | join(" ")' <<<"$out")" = "check check review" ]
}
test_only_review_drops_cap_escalation() {
  fresh; for h in "$H1" "$H2" "$H3"; do AT=2026-12-09T08:00:00Z fl record OPS-7 "$PRK" "$h" ci >/dev/null; done
  out="$(ir OPS-7 red "$H4" | board | route2 '' review)"
  t [ "$(jq -c '[.actions, .deferred] | add' <<<"$out")" = "[]" ]
  t [ "$(ir OPS-7 red "$H4" | board | route2 'OPS-1:build' escalate | jq -r '.actions[0].reason')" = "fix-cap-3/3" ]
}

for f in $(declare -F | awk '/ test_/{print $3}'); do "$f"; done
echo "dispatch-fix-loop: $pass passed, $fail failed"; [ "$fail" -eq 0 ]
