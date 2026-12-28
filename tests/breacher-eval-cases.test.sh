#!/usr/bin/env bash
# Tests for evals/breacher/validate.sh and the Breacher golden tickets. Usage: bash tests/breacher-eval-cases.test.sh
# Never runs a model: it runs the fixtures' tests with node --test (no install, no network).
set -euo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
bdir="$here/evals/breacher"
val="$bdir/validate.sh"
pass=0; fail=0
t() { if "$@"; then pass=$((pass+1)); else echo "  FAIL: ${FUNCNAME[1]:-}: $*"; fail=$((fail+1)); fi; }
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT

# run <dir>: prints "<exit code>|<first stderr line>".
run() { set +e; local err; err="$(bash "$val" "$1" 2>&1 >/dev/null)"; local c=$?; set -e; echo "$c|${err%%$'\n'*}"; }
# copy <name>: a fresh copy of the template and cases in the temp dir.
copy() { rm -rf "${tmp:?}/$1"; mkdir -p "$tmp/$1"; cp -R "$bdir/template" "$bdir/cases" "$tmp/$1/"; echo "$tmp/$1"; }
# broken <dir> <want>: exit 2 and the message names <want>.
broken() { local out; out="$(run "$1")"; [[ "$out" == 2\|*"$2"* ]] || { echo "    got: $out" >&2; return 1; }; }
jqset() { local f="$1"; shift; jq "$@" "$f" >"$f.new" && mv "$f.new" "$f"; }

test_real_cases_valid() { t [ "$(run "$bdir")" = "0|" ]; }
test_cases_cover_each_kind() {
  t [ "$(cd "$bdir/cases" && find . -mindepth 1 -maxdepth 1 -type d | sort | tr '\n' ' ')" = "./adapter-user-fetch ./bugfix-truncate ./feature-slugify ./feature-verify-quote " ]
  t [ "$(jq -s -c 'map(.kind) | sort' "$bdir"/cases/*/case.json)" = '["adapter","bugfix","feature","feature"]' ]
  # The Frisco case states the whole-word rule its first ticket left out.
  t grep -q 'uninterested' "$bdir/cases/feature-verify-quote/ticket.md"
}
test_template_has_no_deps() {
  t [ "$(jq -r '.scripts.check' "$bdir/template/package.json")" = "node --test" ]
  t [ "$(jq -r 'has("dependencies") or has("devDependencies")' "$bdir/template/package.json")" = false ]
  t grep -q 'no `any`' "$bdir/template/CLAUDE.md"
}
test_not_registered() { t bash -c '! grep -q "evals/breacher" "$1"' _ "$here/ops/projects.tsv"; }
test_reference_removed() {
  local d; d="$(copy noref)"
  rm -r "$d/cases/feature-slugify/reference"
  t broken "$d" "feature-slugify"
}
test_reference_does_not_pass() {
  local d; d="$(copy badref)"
  printf 'export function truncate(text: string, max: number): string {\n  return text.slice(0, max) + "…";\n}\n' >"$d/cases/bugfix-truncate/reference/src/text.ts"
  t broken "$d" "bugfix-truncate: hidden tests fail on template + reference"
}
test_trivially_green() {
  local d; d="$(copy green)"
  rm "$d"/cases/adapter-user-fetch/hidden/*.test.ts
  printf 'import { test } from "node:test";\nimport assert from "node:assert/strict";\ntest("x", () => {\n  assert.ok(1); assert.ok(2); assert.ok(3); assert.ok(4); assert.ok(5);\n});\n' \
    >"$d/cases/adapter-user-fetch/hidden/green.test.ts"
  t broken "$d" "adapter-user-fetch: hidden tests pass on the template"
}
test_template_check_fails() {
  local d; d="$(copy tplfail)"
  printf 'import { test } from "node:test";\nimport assert from "node:assert/strict";\ntest("broken", () => { assert.equal(1, 2); });\n' >"$d/template/test/broken.test.ts"
  t broken "$d" "template: check fails"
}
test_assertion_count() {
  local d; d="$(copy few)"
  printf 'import { test } from "node:test";\nimport assert from "node:assert/strict";\ntest("x", () => { assert.ok(false); });\n' >"$d/cases/feature-slugify/hidden/slugify.test.ts"
  t broken "$d" "feature-slugify: hidden tests have 1 assertions (want 5-10)"
}
test_bad_case_json() {
  local d
  d="$(copy kind)"; jqset "$d/cases/feature-slugify/case.json" '.kind = "refactor"'; t broken "$d" "feature-slugify: case.json"
  d="$(copy id)"; jqset "$d/cases/feature-slugify/case.json" '.id = "other"'; t broken "$d" "feature-slugify: case.json"
  d="$(copy key)"; jqset "$d/cases/feature-slugify/case.json" '.extra = 1'; t broken "$d" "feature-slugify: case.json"
  d="$(copy max)"; jqset "$d/cases/feature-slugify/case.json" '.maxDiffLines = 0'; t broken "$d" "feature-slugify: case.json"
}
test_ticket_sections() {
  local d; d="$(copy tk)"
  printf '**Goal:** do it.\n' >"$d/cases/bugfix-truncate/ticket.md"
  t broken "$d" "bugfix-truncate: ticket.md"
}
test_missing_kind() {
  local d; d="$(copy nokind)"
  rm -r "$d/cases/adapter-user-fetch"
  t broken "$d" "adapter"
}

for f in $(declare -F | awk '/ test_/{print $3}'); do "$f"; done
echo "breacher-eval-cases: $pass passed, $fail failed"; [ "$fail" -eq 0 ]
