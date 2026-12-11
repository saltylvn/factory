#!/usr/bin/env bash
# Tests for skills/dispatch/scripts/settings-audit.sh (OPS-170): the Factory settings doc may change only with a
# matching War Room Setup audit comment; otherwise dispatch holds auto-approve and auto-merge. Linear is mocked:
# the script gets get_document and list_comments output as JSON on stdin and never calls anything.
# Usage: bash tests/settings-audit.test.sh
set -euo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
sa="$here/skills/dispatch/scripts/settings-audit.sh"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
t() { if "$@"; then pass=$((pass+1)); else echo "  FAIL: ${FUNCNAME[1]:-}: $*"; fail=$((fail+1)); fi; }
export FACTORY_ROOT="$tmp" DISPATCH_LOG="$tmp/logs/dispatch.log" DISPATCH_NOW=2026-12-08T12:00:00-0800
fresh() { rm -rf "$tmp/logs"; }

MD="$(printf '# Factory settings\n\n```json\n{"version":1,"mode":"express","repos":{"saltylvn/the-war-room":"express","saltylvn/the-factory":"guarded"},"updatedAt":"2026-12-08T19:00:00Z"}\n```\n')"
AUDIT='[Commander] Mode → express; repos: saltylvn/the-factory=guarded, saltylvn/the-war-room=express'
# inp <updatedAt> <comments json> [content]: the dispatch input (get_document fields + Factory project comments).
inp() { jq -cn --arg u "$1" --argjson c "$2" --arg md "${3:-$MD}" \
  '{doc: {content: $md, updatedAt: $u, updatedBy: {id: "u1", name: "saltylvn"}}, comments: $c}'; }
cm() { jq -cn --arg b "$1" --arg at "$2" '[{body: $b, createdAt: $at}]'; }
run() { out="$(bash "$sa" 2>"$tmp/err")" && code=0 || code=$?; }
verify() { local r=0; jq -r '.doc.content' <<<"$1" | bash "$sa" verify 2>/dev/null || r=$?; echo "$r"; }
held() { t [ "$code" -eq 0 ]; t grep -qx "AUDIT=hold REASON=$1" <<<"$out"; t grep -qx 'ESCALATE=yes' <<<"$out"; t [ ! -e "$tmp/logs/settings-audited" ]; }

test_audited_change_ok() { fresh; local i; i="$(inp 2026-12-08T19:00:00.100Z "$(cm "$AUDIT" 2026-12-08T19:00:00.500Z)")"
  run <<<"$i"; t [ "$code" -eq 0 ]; t grep -qx 'AUDIT=ok REASON=audited' <<<"$out"; t grep -qx 'ESCALATE=no' <<<"$out"
  t [ "$(verify "$i")" = 0 ]; }
test_unaudited_change_holds() { fresh; local i; i="$(inp 2026-12-08T19:00:00Z '[]')"; run <<<"$i"
  held settings-changed-unaudited; t [ "$(verify "$i")" = 1 ]; }
# Same-second boundary: times compare to the second, so a comment earlier in the edit's own second counts as audited.
# Harmless: the comment must still carry the doc's exact mode and repos.
test_same_second_counts() { fresh; run <<<"$(inp 2026-12-08T19:00:00.900Z "$(cm "$AUDIT" 2026-12-08T19:00:00.100Z)")"
  t grep -qx 'AUDIT=ok REASON=audited' <<<"$out"; }
test_audit_before_edit_holds() { fresh; run <<<"$(inp 2026-12-08T19:30:00Z "$(cm "$AUDIT" 2026-12-08T19:00:01Z)")"; held settings-changed-unaudited; }
test_audit_for_other_settings_holds() { fresh
  run <<<"$(inp 2026-12-08T19:00:00Z "$(cm '[Commander] Mode → guarded; repos: saltylvn/the-factory=guarded, saltylvn/the-war-room=express' 2026-12-08T19:00:01Z)")"
  held settings-changed-unaudited; }
test_audit_missing_repo_holds() { fresh
  run <<<"$(inp 2026-12-08T19:00:00Z "$(cm '[Commander] Mode → express; repos: saltylvn/the-war-room=express' 2026-12-08T19:00:01Z)")"
  held settings-changed-unaudited; }
test_audit_order_free() { fresh
  run <<<"$(inp 2026-12-08T19:00:00Z "$(cm '[Commander] Mode → express; repos: saltylvn/the-war-room=express, saltylvn/the-factory=guarded' 2026-12-08T19:00:01Z)")"
  t grep -qx 'AUDIT=ok REASON=audited' <<<"$out"; }
test_audit_with_prefix_text_holds() { fresh
  run <<<"$(inp 2026-12-08T19:00:00Z "$(cm "[Breacher] $AUDIT" 2026-12-08T19:00:01Z)")"; held settings-changed-unaudited; }
test_empty_repos_audit() { fresh; local md; md="$(printf '```json\n{"version":1,"mode":"guarded","repos":{},"updatedAt":"2026-12-08T19:00:00Z"}\n```\n')"
  run <<<"$(inp 2026-12-08T19:00:00Z "$(cm '[Commander] Mode → guarded; repos: none' 2026-12-08T19:00:01Z)" "$md")"; t grep -qx 'AUDIT=ok REASON=audited' <<<"$out"; }
# Fail closed: unreadable doc metadata, comments or settings block.
test_no_doc_holds()       { fresh; run <<<'{"doc": null, "comments": []}'; held settings-unreadable; }
test_no_comments_holds()  { fresh; run <<<"$(inp 2026-12-08T19:00:00Z '[]' | jq -c 'del(.comments)')"; held settings-unreadable; }
test_bad_updated_at()     { fresh; run <<<"$(inp yesterday "$(cm "$AUDIT" 2026-12-08T19:00:01Z)")"; held settings-unreadable; }
test_not_json_holds()     { fresh; run <<<'not json'; held settings-unreadable; }
test_bad_settings_block() { fresh; run <<<"$(inp 2026-12-08T19:00:00Z "$(cm "$AUDIT" 2026-12-08T19:00:01Z)" 'no json block')"; held settings-unreadable; }
test_no_editor_holds()    { fresh; run <<<"$(inp 2026-12-08T19:00:00Z "$(cm "$AUDIT" 2026-12-08T19:00:01Z)" | jq -c 'del(.doc.updatedBy)')"; held settings-unreadable; }
# The log: one row per run with updatedAt, editor and whether it changed since the last run.
test_logs_each_run() { fresh; local i; i="$(inp 2026-12-08T19:00:00Z "$(cm "$AUDIT" 2026-12-08T19:00:01Z)")"
  run <<<"$i"; t grep -qx 'CHANGED=yes' <<<"$out"; run <<<"$i"; t grep -qx 'CHANGED=no' <<<"$out"
  t [ "$(wc -l < "$tmp/logs/settings-doc.tsv" | tr -d ' ')" = 2 ]
  t [ "$(tail -1 "$tmp/logs/settings-doc.tsv")" = "$DISPATCH_NOW	2026-12-08T19:00:00Z	saltylvn	u1	no	ok	audited" ]; }
test_hold_persists_until_audited() { fresh; run <<<"$(inp 2026-12-08T19:00:00Z '[]')"; run <<<"$(inp 2026-12-08T19:00:00Z '[]')"
  held settings-changed-unaudited; t grep -qx 'CHANGED=no' <<<"$out"; }
test_editor_text_is_data() { fresh; run <<<"$(inp 2026-12-08T19:00:00Z '[]' | jq -c '.doc.updatedBy.name = "a\tb\n$(touch pwned)"')"
  t [ "$(tail -1 "$tmp/logs/settings-doc.tsv" | awk -F'\t' '{print NF}')" = 7 ]; t [ ! -e pwned ]; }
# verify: auto-approve.sh and merge-gate.sh act only on the exact doc text this run audited.
test_verify_other_content_fails() { fresh; run <<<"$(inp 2026-12-08T19:00:00Z "$(cm "$AUDIT" 2026-12-08T19:00:01Z)")"
  t [ "$(printf 'edited\n%s\n' "$MD" | { bash "$sa" verify 2>/dev/null && echo 0 || echo 1; })" = 1 ]; }
test_verify_without_stamp_fails() { fresh; t [ "$(printf '%s\n' "$MD" | { bash "$sa" verify 2>/dev/null && echo 0 || echo 1; })" = 1 ]; }
test_kill_switch() { fresh; touch "$tmp/.kill-switch"; run <<<"$(inp 2026-12-08T19:00:00Z "$(cm "$AUDIT" 2026-12-08T19:00:01Z)")"
  rm -f "$tmp/.kill-switch"; t [ "$code" -eq 3 ]; t [ ! -e "$tmp/logs/settings-audited" ]; }
# Docs: the settings file changes only by PR since phase 6, so dispatch no longer runs this audit or escalates a hold;
# modes.md names OPS-170 as an Express precondition.
test_dispatch_does_not_run_audit() { local d="$here/skills/dispatch/SKILL.md"
  t grep -q 'no audit step' "$d"; t grep -q 'ops/factory-settings.md' "$d"
  t [ "$(grep -c 'settings-audit.sh\|settings-changed-unaudited\|Factory settings changed without audit' "$d")" -eq 0 ]; }
test_modes_names_precondition() { t grep -qE 'OPS-165.*OPS-170|OPS-170.*OPS-165' "$here/playbook/patterns/modes.md"; }

for f in $(declare -F | awk '/ test_/{print $3}'); do "$f"; done
echo "settings-audit: $pass passed, $fail failed"; [ "$fail" -eq 0 ]
