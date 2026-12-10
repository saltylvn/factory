#!/usr/bin/env bash
# Tests for skills/dispatch/scripts/settings.sh (Factory settings doc -> mode and per-repo settings).
# Usage: bash tests/settings.test.sh
set -euo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
ss="$here/skills/dispatch/scripts/settings.sh"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
t() { if "$@"; then pass=$((pass+1)); else echo "  FAIL: ${FUNCNAME[1]:-}: $*"; fail=$((fail+1)); fi; }

# A registry with the factory, war-room, one product repo and one sandbox repo.
mkdir -p "$tmp/ops"
printf '%s\n' '# header' \
  "$(printf 'Factory\tsaltylvn/the-factory\t.\tbash scripts/check.sh\tready')" \
  "$(printf 'War Room\tsaltylvn/the-war-room\tprojects/war-room\t-\tready')" \
  "$(printf 'frisco\tsaltylvn/frisco\tprojects/frisco\t-\tready')" \
  "$(printf 'pilot\tsaltylvn/pilot\tprojects/_sandbox/pilot\t-\tready')" > "$tmp/ops/projects.tsv"

# doc <json>...: a markdown doc with one fenced json block per argument.
doc() { printf '# Factory settings\n\nEdit the block below.\n'; for j in "$@"; do printf '\n```json\n%s\n```\n' "$j"; done; printf '\nNotes after.\n'; }
# run [env...]: settings.sh on stdin; stdout to $tmp/out, stderr to $tmp/err, exit code to $tmp/rc.
run() { local rc=0; env FACTORY_ROOT="$tmp" "$@" bash "$ss" >"$tmp/out" 2>"$tmp/err" <"$tmp/in" || rc=$?; echo "$rc" >"$tmp/rc"; }
out() { cat "$tmp/out"; }
guarded_fallback() { [ "$(cat "$tmp/rc")" = 0 ] && [ "$(out)" = "$(printf 'MODE=guarded\nREPOS=none')" ] && [ "$(wc -l <"$tmp/err" | tr -d ' ')" = 1 ]; }
J() { printf '{"version":1,"mode":"%s","repos":{%s},"updatedAt":"2026-12-08T09:00:00Z"}' "$1" "$2"; }
valid="$(J express '"saltylvn/the-factory":"express","saltylvn/the-war-room":"guarded","saltylvn/pilot":"prototype"')"

test_valid() {
  doc "$valid" >"$tmp/in"; run
  t [ "$(cat "$tmp/rc")" = 0 ]
  t [ "$(out)" = "$(printf 'MODE=express\nREPO saltylvn/pilot prototype\nREPO saltylvn/the-factory express\nREPO saltylvn/the-war-room guarded')" ]
  t [ ! -s "$tmp/err" ]
}
test_valid_from_file_arg() {
  doc "$valid" >"$tmp/doc.md"; : >"$tmp/in"; local rc=0
  FACTORY_ROOT="$tmp" bash "$ss" "$tmp/doc.md" >"$tmp/out" 2>"$tmp/err" || rc=$?
  t [ "$rc" = 0 ]; t [ "$(head -1 "$tmp/out")" = MODE=express ]
}
test_missing_block()     { doc >"$tmp/in"; run; t guarded_fallback; t grep -q 'no json block' "$tmp/err"; }
test_empty_input()       { : >"$tmp/in"; run; t guarded_fallback; }
test_missing_file()      { local rc=0; FACTORY_ROOT="$tmp" bash "$ss" "$tmp/nope.md" >"$tmp/out" 2>"$tmp/err" </dev/null || rc=$?; echo "$rc" >"$tmp/rc"; t guarded_fallback; }
test_two_blocks()        { doc "$valid" "$valid" >"$tmp/in"; run; t guarded_fallback; t grep -q 'more than one json block' "$tmp/err"; }
test_unclosed_block()    { printf '```json\n%s\n' "$valid" >"$tmp/in"; run; t guarded_fallback; }
test_not_json()          { doc '{"version": 1, "mode":' >"$tmp/in"; run; t guarded_fallback; }
test_bad_mode_enum()     { doc "$(J turbo '"saltylvn/the-factory":"guarded"')" >"$tmp/in"; run; t guarded_fallback; }
test_mode_missing()       { doc '{"version":1,"repos":{},"updatedAt":"2026-12-08T09:00:00Z"}' >"$tmp/in"; run; t guarded_fallback; }
test_mode_number()        { doc '{"version":1,"mode":5,"repos":{},"updatedAt":"2026-12-08T09:00:00Z"}' >"$tmp/in"; run; t guarded_fallback; }
test_mode_null()          { doc '{"version":1,"mode":null,"repos":{},"updatedAt":"2026-12-08T09:00:00Z"}' >"$tmp/in"; run; t guarded_fallback; }
test_bad_repo_enum()     { doc "$(J guarded '"saltylvn/the-factory":"yolo"')" >"$tmp/in"; run; t guarded_fallback; }
test_bad_repo_name()     { doc "$(J guarded '"factory":"guarded"')" >"$tmp/in"; run; t guarded_fallback; }
test_bad_version()       { doc '{"version":2,"mode":"guarded","repos":{},"updatedAt":"2026-12-08T09:00:00Z"}' >"$tmp/in"; run; t guarded_fallback; }
test_missing_updated_at(){ doc '{"version":1,"mode":"guarded","repos":{}}' >"$tmp/in"; run; t guarded_fallback; }
test_repos_not_object()  { doc '{"version":1,"mode":"guarded","repos":[],"updatedAt":"2026-12-08T09:00:00Z"}' >"$tmp/in"; run; t guarded_fallback; }
test_unlisted_repo() {
  # Unlisted repos get no line: the consumer reads them as guarded (documented in modes.md).
  doc "$(J express '"saltylvn/the-factory":"express"')" >"$tmp/in"; run
  t [ "$(out)" = "$(printf 'MODE=express\nREPO saltylvn/the-factory express')" ]
  t bash -c "! grep -q war-room '$tmp/out'"
}
test_locked_product_repo() {
  doc "$(J express '"saltylvn/frisco":"express","saltylvn/other":"prototype","saltylvn/pilot":"express"')" >"$tmp/in"; run
  t [ "$(cat "$tmp/rc")" = 0 ]
  t grep -qx 'REPO saltylvn/frisco off' "$tmp/out"
  t grep -qx 'REPO saltylvn/other off' "$tmp/out"
  t grep -qx 'REPO saltylvn/pilot express' "$tmp/out"   # sandbox repos are not locked
  t grep -q 'FACTORY_FIRST' "$tmp/err"
}
test_product_guarded_unchanged() { doc "$(J express '"saltylvn/frisco":"guarded"')" >"$tmp/in"; run; t grep -qx 'REPO saltylvn/frisco guarded' "$tmp/out"; }
test_factory_first_off() {
  doc "$(J express '"saltylvn/frisco":"express"')" >"$tmp/in"; run FACTORY_FIRST=0
  t grep -qx 'REPO saltylvn/frisco express' "$tmp/out"
}
test_factory_first_garbage_stays_locked() {
  doc "$(J express '"saltylvn/frisco":"express"')" >"$tmp/in"; run FACTORY_FIRST=no
  t grep -qx 'REPO saltylvn/frisco off' "$tmp/out"
}
test_prototype_on_factory() {
  doc "$(J express '"saltylvn/the-factory":"prototype"')" >"$tmp/in"; run FACTORY_FIRST=0
  t [ "$(cat "$tmp/rc")" = 0 ]
  t grep -qx 'REPO saltylvn/the-factory guarded' "$tmp/out"
  t grep -q 'prototype' "$tmp/err"
}
test_repo_case_insensitive_lock() { doc "$(J express '"SaltyLvn/The-Factory":"prototype"')" >"$tmp/in"; run; t grep -qx 'REPO SaltyLvn/The-Factory guarded' "$tmp/out"; }
test_text_is_data() {
  doc "$(J guarded '"saltylvn/the-factory":"guarded"')" | sed 's/Notes after./$(touch '"${tmp//\//\\/}"'\/pwned)/' >"$tmp/in"; run
  t [ ! -e "$tmp/pwned" ]; t [ "$(head -1 "$tmp/out")" = MODE=guarded ]
}
test_modes_doc_seed_is_valid() {
  # The seed block in playbook/patterns/modes.md must itself parse (it is what the Linear doc holds).
  cp "$here/playbook/patterns/modes.md" "$tmp/in"; run
  t [ "$(out)" = "$(printf 'MODE=guarded\nREPO saltylvn/the-factory guarded\nREPO saltylvn/the-war-room guarded')" ]
}

for f in $(declare -F | awk '/ test_/{print $3}'); do "$f"; done
echo "settings: $pass passed, $fail failed"; [ "$fail" -eq 0 ]
