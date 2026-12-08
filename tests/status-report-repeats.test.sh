#!/usr/bin/env bash
# Tests for skills/status-report/scripts/repeats.sh with a stubbed gh. Usage: bash tests/status-report-repeats.test.sh
set -euo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
script="$here/skills/status-report/scripts/repeats.sh"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin" "$tmp/fx"
pass=0; fail=0
t() { if "$@"; then pass=$((pass+1)); else echo "  FAIL: ${FUNCNAME[1]:-}: $*"; fail=$((fail+1)); fi; }

cat > "$tmp/bin/gh" <<'STUB'
#!/usr/bin/env bash
# Stub: print $FX_DIR/<owner>__<repo>.json for -R <owner>/<repo>; no fixture → fail; record every call.
echo "$*" >> "$STUB_LOG"
repo=""; while [[ $# -gt 0 ]]; do [[ "$1" == "-R" ]] && repo="$2"; shift; done
f="$FX_DIR/${repo//\//__}.json"
[[ -r "$f" ]] || { echo "GraphQL: Could not resolve to a Repository" >&2; exit 1; }
cat "$f"
STUB
chmod +x "$tmp/bin/gh"
export PATH="$tmp/bin:$PATH" STUB_LOG="$tmp/calls.log" FX_DIR="$tmp/fx"
# Fixed clock: 2026-12-08T12:00:00Z, so "last 30 days" starts 2026-11-08T12:00:00Z.
export REPEATS_NOW=1796731200

# review <login> <body> <submittedAt>
review() { jq -cn --arg l "$1" --arg b "$2" --arg at "$3" '{author:{login:$l}, body:$b, state:"COMMENTED", submittedAt:$at}'; }
# pr <number> <reviews...>
pr() { local n="$1"; shift; printf '%s\n' "$@" | jq -cs --argjson n "$n" '{number:$n, reviews:.}'; }
recent="2026-12-07T10:00:00Z"; old="2026-10-01T10:00:00Z"
S1=$'[Sentinel] Round 1/3 · CHANGES\nFAIL [cat:tests-missing] no test\n1. [cat:tests-missing] add a test'

# o/alpha: tests-missing in #1 and #2 (count 2 → listed); error-swallowed once (→ not listed);
# scope-creep only in a non-Sentinel review (→ ignored); any-type twice but once is older than 30 days.
{
  pr 1 "$(review sentinel-bot "$S1" "$recent")" \
       "$(review sentinel-bot $'[Sentinel] Round 1/3 · CHANGES\n1. [cat:error-swallowed] dropped' "$recent")"
  pr 2 "$(review sentinel-bot "$S1" "$recent")" \
       "$(review someone $'Looks off\n1. [cat:scope-creep] extra' "$recent")" \
       "$(review breacher $'[Breacher] Round 1/3 fixes pushed:\n1. [cat:scope-creep] trimmed' "$recent")"
  pr 3 "$(review sentinel-bot $'[Sentinel] Round 1/3 · CHANGES\n1. [cat:any-type] any' "$recent")" \
       "$(review sentinel-bot $'[Sentinel] Round 1/3 · CHANGES\n1. [cat:any-type] any' "$old")"
} | jq -cs . > "$tmp/fx/o__alpha.json"
# o/beta: tests-missing once more (adds to the total across repos) and scope-creep once.
{
  pr 7 "$(review sentinel-bot $'[Sentinel] Round 2/3 · CHANGES\n1. [cat:tests-missing] still none\n2. [cat:scope-creep] extra' "$recent")"
} | jq -cs . > "$tmp/fx/o__beta.json"
echo '[]' > "$tmp/fx/o__empty.json"
# o/broken has no fixture, so gh fails for it.

printf '# comment\n\nA\to/alpha\t.\t-\tready\nX\to/broken\tp/x\t-\tready\nB\to/beta\tp/b\t-\tready\nE\to/empty\tp/e\t-\tready\n' > "$tmp/projects.tsv"
set +e; out="$(bash "$script" "$tmp/projects.tsv" 2>"$tmp/err")"; code=$?; set -e
has() { grep -qF -- "$1" <<<"$out"; }

test_repeat_listed() {
  t [ "$code" -eq 0 ]
  t has "REPEATS (1)"
  t has "- tests-missing ×3 (alpha#1, alpha#2, beta#7) → make it a rule"
}
test_single_not_listed() {
  t [ "$(grep -c 'error-swallowed' <<<"$out")" -eq 0 ]
}
test_non_sentinel_ignored() {
  # scope-creep: 1 Sentinel finding (beta#7) + 2 non-Sentinel mentions → still only 1.
  t [ "$(grep -c 'scope-creep' <<<"$out")" -eq 0 ]
}
test_old_reviews_ignored() {
  t [ "$(grep -c 'any-type' <<<"$out")" -eq 0 ]
}
test_failing_repo_isolated() {
  t has "broken: unavailable"
  t [ "$(grep -c 'unavailable' <<<"$out")" -eq 1 ]
  t has "beta#7"
}
test_read_only_gh() {
  # every gh call is a read-only "pr list --state all" with number,reviews
  t [ -s "$STUB_LOG" ]
  t [ "$(grep -vc '^pr list ' "$STUB_LOG" || true)" -eq 0 ]
  t [ "$(grep -c -- '--state all' "$STUB_LOG")" -eq 4 ]
  t [ "$(grep -c -- '--json number,reviews' "$STUB_LOG")" -eq 4 ]
}
test_none() {
  printf 'E\to/empty\tp/e\t-\tready\n' > "$tmp/none.tsv"
  local o; o="$(bash "$script" "$tmp/none.tsv")"
  t [ "$o" = "REPEATS (0): none" ]
}
test_missing_registry() {
  set +e; bash "$script" "$tmp/missing.tsv" >/dev/null 2>&1; local c=$?; set -e
  t [ "$c" -eq 2 ]
}

test_repeat_listed; test_single_not_listed; test_non_sentinel_ignored; test_old_reviews_ignored
test_failing_repo_isolated; test_read_only_gh; test_none; test_missing_registry
echo "sitrep-repeats: $pass passed, $fail failed"; [ "$fail" -eq 0 ]
