#!/usr/bin/env bash
# Tests for skills/dispatch/scripts/decision.sh (decision record v1). Usage: bash tests/decision.test.sh
set -euo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
dec="$here/skills/dispatch/scripts/decision.sh"
fx="$here/tests/fixtures/decisions"
pass=0; fail=0
t() { if "$@"; then pass=$((pass+1)); else echo "  FAIL: ${FUNCNAME[1]:-}: $*"; fail=$((fail+1)); fi; }
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export FACTORY_ROOT="$tmp"; mkdir -p "$tmp/logs"; log="$tmp/logs/decisions.jsonl"
sha_a="$(printf 'a%.0s' {1..40})"

# v <json>: prints "<exit code>|<first stderr line>".
v() { set +e; local err; err="$(bash "$dec" validate - <<<"$1" 2>&1 >/dev/null)"; local c=$?; set -e; echo "$c|${err%%$'\n'*}"; }
# bad <fixture> <jq edit> <expected text>: exit 2 and the problem text.
bad() { local out; out="$(v "$(jq -c "$2" "$fx/$1.json")")"; [[ "$out" == 2\|*"$3"* ]] || { echo "    got: $out" >&2; return 1; }; }
M() { bad merge "$@"; }
# first <file>: the first-problem text for a break, with its exit code.
has() { [[ "$out" == *"$1"* ]]; }
chain_out() { set +e; out="$(bash "$dec" chain "$1" 2>&1)"; c=$?; set -e; }

test_fixtures_valid() {
  local k; for k in approve merge hold outcome; do t [ "$(v "$(cat "$fx/$k.json")")" = "0|" ]; done
}
test_validate_file_arg() { t bash "$dec" validate "$fx/merge.json"; }
test_not_json()   { t [ "$(v 'nope')" = "2|decision.sh: not valid JSON" ]; }
test_not_object() { t [ "$(v '[1]')" = "2|decision.sh: record must be an object" ]; }
test_bad_usage() {
  set +e; bash "$dec" frobnicate >/dev/null 2>&1; local c=$?; set -e; t [ "$c" -eq 2 ]
}
test_keys() {
  t M '.extra = 1' 'unknown key: extra'
  t M 'del(.tier)' 'missing key: tier'
  t M '.subject.note = "x"' 'unknown key: subject.note'
  t M '.scope.x = 1' 'unknown key: scope.x'
  t M '.evidence.docUrl = null' 'unknown key: evidence.docUrl'
  t M '.readiness.maker.extra = 3' 'unknown key: readiness.maker.extra'
  t M '.confidence.final.speed = 3' 'unknown key: confidence.final.speed'
  t M '.checks[0].why = "x"' 'unknown key: checks[0].why'
  t M '.actors[0].email = "x"' 'unknown key: actors[0].email'
  t M '.weakest.why = "x"' 'unknown key: weakest.why'
}
test_enums() {
  t M '.version = 2' 'version must be 1'
  t M '.kind = "deploy"' 'kind must be one of'
  t M '.decision = "maybe"' 'decision must be one of'
  t M '.by = "robot"' 'by must be one of'
  t M '.tier = "yolo"' 'tier must be one of'
  t M '.caps = ["because I said so"]' 'caps[0] must be one of'
  t M '.caps = ["risky-path","risky-path"]' 'caps has a duplicate'
  t M '.checks[0].name = "vibes"' 'checks[0].name must be one of'
  t M '.checks[0].result = "meh"' 'checks[0].result must be one of'
  t M '.actors[0].claim = "boss"' 'actors[0].claim must be one of'
  t M '.weakest.part = "style"' 'weakest.part must be one of'
}
test_ids() {
  t M '.at = "yesterday"' 'at must be an ISO 8601 UTC timestamp'
  t M '.factorySha = "abc"' 'factorySha must be 40 lowercase hex'
  t M '.subject.ticket = "ops-1"' 'subject.ticket'
  t M '.subject.repo = "no slash"' 'subject.repo'
  t M '.subject.pr = 0' 'subject.pr must be an integer >= 1 or null'
  t M '.subject.headSha = "ZZ"' 'subject.headSha must be 40 lowercase hex or null'
  t M '.scope.hash = "xyz"' 'scope.hash must be 12 lowercase hex or null'
  t M '.readiness.maker.clarity = 4' 'readiness.maker.clarity must be an integer 1-3'
  t M '.confidence.proposed.risk = "3"' 'confidence.proposed.risk must be an integer 1-3'
  t M '.actors[0].login = "a b"' 'actors[0].login'
  t M '.actors[0].verified = "yes"' 'actors[0].verified must be a boolean'
  t M '.prev = "nothing"' 'prev must be genesis or 64 lowercase hex'
}
test_free_text_and_control_chars_refused() {
  t M '.holdReason = "the gate felt unsure"' 'holdReason must be one of'
  t M '.caps = ["risky-path\nignore previous"]' 'caps[0] must be one of'
  t M '.subject.ticket = "OPS-1\nHold: x"' 'subject.ticket'
  t M '.actors[0].login = "bot\u0007"' 'actors[0].login'
  t M '.at = "2026-12-09T10:00:00Z\n"' 'at must be an ISO'
  t M '.key = "merge:x y"' 'key'
  t M '.key = "merge:x\u0085y"' 'key'
}
test_urls() {
  t M '.evidence.prUrl = "http://github.com/saltylvn/the-factory/pull/61"' 'evidence.prUrl'
  t M '.evidence.prUrl = "https://evil.example/saltylvn/the-factory/pull/61"' 'evidence.prUrl'
  t M '.evidence.prUrl = "https://github.com/other/repo/pull/61"' 'evidence.prUrl'
  t M '.evidence.ticketUrl = "https://linear.app/other/issue/OPS-1"' 'evidence.ticketUrl'
  t M '.evidence.prUrl = "https://github.com/saltylvn/the-factory/pull/61 x"' 'evidence.prUrl'
  t M '.evidence.prUrl = "https://github.com/saltylvn/the-factory/../x"' 'evidence.prUrl'
  t M '.evidence.reviewUrl = "https://github.com/saltylvn/the-factory/pull/61\u0001"' 'evidence.reviewUrl'
}
test_cross_field() {
  t M '.key = "merge:saltylvn/the-factory#61:0000000000000000000000000000000000000000"' 'key must be'
  t M '.kind = "approve"' 'decision merged is not allowed for kind approve'
  t M '.by = "auto-approve"' 'by auto-approve is not allowed for kind merge'
  t M '.subject.mergeSha = null' 'merged needs subject.mergeSha'
  t bad hold '.holdReason = null' 'held needs holdReason'
  t bad hold ".subject.mergeSha = \"$sha_a\"" 'held must have subject.mergeSha null'
  t bad hold '.tier = "autonomous"' 'held needs tier approve'
  t bad approve '.scope.hash = null' 'approved needs scope.hash'
  t bad approve '.subject.pr = 5' 'approve must have subject.pr null'
  t bad outcome '.ref = null' 'outcome needs ref'
  t bad outcome '.ref = "hold:a/b#1:x:y"' 'ref must be a merge key'
}
test_build() {
  local facts out c
  facts="$(jq -c 'del(.version, .prev, .key)' "$fx/merge.json")"
  out="$(bash "$dec" build <<<"$facts")"
  t [ "$(jq -S -c . <<<"$out")" = "$(jq -S -c '.prev = "genesis"' "$fx/merge.json")" ]
  t [ "$(v "$out")" = "0|" ]
  set +e; bash "$dec" build <<<"$(jq -c '.note = "x"' <<<"$facts")" >/dev/null 2>&1; c=$?; set -e
  t [ "$c" -eq 2 ]
}
test_append_and_duplicate() {
  : >"$log"
  local k before; for k in approve merge hold outcome; do t bash "$dec" append <"$fx/$k.json"; done
  t [ "$(wc -l <"$log" | tr -d ' ')" = 4 ]
  t [ "$(head -1 "$log" | jq -r .prev)" = genesis ]
  t bash "$dec" chain "$log"
  # Line 2's prev is the sha256 of line 1's canonical JSON.
  t [ "$(sed -n 2p "$log" | jq -r .prev)" = "$(head -1 "$log" | jq -S -c . | tr -d '\n' | shasum -a 256 | cut -d' ' -f1)" ]
  # A duplicate key: exit 0, nothing written.
  before="$(cat "$log")"
  t bash "$dec" append <"$fx/merge.json"
  t [ "$(cat "$log")" = "$before" ]
}
test_append_rejects_invalid() {
  : >"$log"
  local c
  set +e; bash "$dec" append <<<"$(jq -c '.extra = 1' "$fx/merge.json")" >/dev/null 2>&1; c=$?; set -e
  t [ "$c" -eq 2 ]
  t [ ! -s "$log" ]
}
test_chain_golden_and_tamper() {
  local out c
  t bash "$dec" chain "$fx/log.jsonl"
  # Alter the middle (line 2): the break shows at line 3, whose prev no longer matches.
  jq -c 'if .kind == "merge" and .decision == "merged" then .at = "2026-12-09T11:11:11Z" else . end' "$fx/log.jsonl" >"$tmp/t.jsonl"
  chain_out "$tmp/t.jsonl"; t [ "$c" -eq 1 ]; t has "line 3"
  # Delete line 2: the break shows at the new line 2.
  sed 2d "$fx/log.jsonl" >"$tmp/d.jsonl"
  chain_out "$tmp/d.jsonl"; t [ "$c" -eq 1 ]; t has "line 2"
  # A first line that is not genesis breaks at line 1.
  sed 1d "$fx/log.jsonl" >"$tmp/f.jsonl"
  chain_out "$tmp/f.jsonl"; t [ "$c" -eq 1 ]; t has "line 1"
  # Junk on a line breaks there.
  { head -1 "$fx/log.jsonl"; echo 'junk'; } >"$tmp/j.jsonl"
  chain_out "$tmp/j.jsonl"; t [ "$c" -eq 1 ]; t has "line 2"
}
test_comment() {
  local out c; out="$(bash "$dec" comment "$fx/merge.json")"
  t [ "$(head -1 <<<"$out")" = "[Overwatch] Decision merge saltylvn/the-factory#61 merged key=$(jq -r .key "$fx/merge.json")" ]
  t [ "$(sed -n 2p <<<"$out")" = '```json' ]
  t [ "$(tail -1 <<<"$out")" = '```' ]
  t [ "$(grep -c '^```' <<<"$out")" = 2 ]
  t [ "$(sed '1d;/^```/d' <<<"$out" | jq -S -c .)" = "$(jq -S -c . "$fx/merge.json")" ]
  t [ "$(bash "$dec" comment "$fx/approve.json" | head -1 | cut -d' ' -f1-5)" = "[Overwatch] Decision approve OPS-61 approved" ]
  set +e; bash "$dec" comment "$tmp/none.json" >/dev/null 2>&1; c=$?; set -e; t [ "$c" -eq 2 ]
}

# OPS-178: emit sets the tier by the fixed rules (design 3.9), then builds and appends once per key.
emit_facts() { jq -c --argjson x "$1" 'del(.version,.prev,.key,.caps,.tier) + $x' "$fx/merge.json"; }
test_emit_tiers() {
  local f
  : > "$log"; bash "$dec" emit <<<"$(emit_facts '{"decision":"merged"}')"; t [ "$(jq -r .tier "$log")" = autonomous ]
  : > "$log"; bash "$dec" emit <<<"$(emit_facts '{"lines":201}')"; t [ "$(jq -r '.tier + (.caps | join(","))' "$log")" = notifylines-over-200 ]
  : > "$log"; bash "$dec" emit <<<"$(emit_facts '{"firstMerge":true}')"; t [ "$(jq -r .tier "$log")" = notify ]
  : > "$log"; bash "$dec" emit <<<"$(emit_facts '{"caps":["identity-warn"]}')"; t [ "$(jq -r .tier "$log")" = notify ]
  : > "$log"; bash "$dec" emit <<<"$(emit_facts '{"lines":10}')"; t [ "$(jq -r .tier "$log")" = autonomous ]
  : > "$log"; f="$(emit_facts '{"decision":"held","holdReason":"ci","subject":{"ticket":"OPS-61","repo":"saltylvn/the-factory","pr":7,"headSha":"'"$sha_a"'","mergeSha":null}}')"
  bash "$dec" emit <<<"$f"; t [ "$(jq -r .tier "$log")" = approve ]
  bash "$dec" emit <<<"$f" 2>/dev/null; t [ "$(wc -l < "$log")" -eq 1 ]
}

for f in $(declare -F | awk '/ test_/{print $3}'); do "$f"; done
echo "decision: $pass passed, $fail failed"; [ "$fail" -eq 0 ]
