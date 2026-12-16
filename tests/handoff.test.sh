#!/usr/bin/env bash
# Tests for skills/breach/scripts/handoff.sh: the Handoff: block format and the facts-only extract (GH-231).
# Usage: bash tests/handoff.test.sh
set -euo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
h="$here/skills/breach/scripts/handoff.sh"
tmp="$(mktemp -d "${TMPDIR:-/tmp}/handoff.XXXXXX")"; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
t() { if "$@"; then pass=$((pass+1)); else echo "  FAIL: $*"; fail=$((fail+1)); fi; }
no() { ! "$@"; }
has() { grep -qF -- "$1" "$tmp/out"; }
check() { set +e; printf '%s\n' "$1" | bash "$h" check >"$tmp/out" 2>"$tmp/err"; local c=$?; set -e; echo "$c"; }
facts() { set +e; printf '%s' "$1" | bash "$h" facts >"$tmp/out" 2>"$tmp/err"; local c=$?; set -e; echo "$c"; }

good=$'[Breacher] GH-7 PR https://github.com/o/r/pull/12 · CI green\nThe parser was wrong because of X; I chose Y.\nHandoff:\nFiles: scripts/a.sh, tests/a.test.sh\nAC1 → tests/a.test.sh test_parses\nAC2 -> none (docs only)\nCommands: bash scripts/check.sh (pass)\nFriction: none\nQUEUE move GH-7 in-review\nQUEUE comment GH-7 breacher-build-12'

# A valid block passes; QUEUE lines after it are ignored; "->" and "→" both work.
t [ "$(check "$good")" -eq 0 ]; t has VALID
# Each rule fails closed with a reason.
t [ "$(check $'[Breacher] done\nno block')" -eq 1 ]; t has 'no Handoff: block'
t [ "$(check $'Handoff:\nAC1 → t\nCommands: c\nFriction: none')" -eq 1 ]; t has 'line 2 must be Files:'
t [ "$(check $'Handoff:\nFiles: a\nCommands: c\nFriction: none')" -eq 1 ]; t has 'at least one AC<n> line'
t [ "$(check $'Handoff:\nFiles: a\nAC1 → t\nAC3 → u\nCommands: c\nFriction: none')" -eq 1 ]; t has 'numbered AC1, AC2'
t [ "$(check $'Handoff:\nFiles: a\nAC1 → t\nFriction: none')" -eq 1 ]; t has 'no Commands: line'
t [ "$(check $'Handoff:\nFiles: a\nAC1 → t\nCommands: c')" -eq 1 ]; t has 'no Friction: line'
t [ "$(check $'Handoff:\nFiles: a\nAC1 → t\nCommands: c\nFriction: none\nAnd here is why it is right.')" -eq 1 ]; t has 'unexpected line'
t [ "$(check $'Handoff:\nFiles: a\nI think this is right\nAC1 → t\nCommands: c\nFriction: none')" -eq 1 ]; t has 'unexpected line 3'
t [ "$(check $'Handoff:\nFiles: a\nAC1 → t\nCommands: c\nCommands: d\nFriction: none')" -eq 1 ]; t has 'more than one Commands:'
t [ "$(check $'Handoff:\nFiles: a\nCommands: c\nAC1 → t\nFriction: none')" -eq 1 ]; t has 'AC lines go before Commands:'
t [ "$(check $'Handoff:\nFiles: \nAC1 → t\nCommands: c\nFriction: none')" -eq 1 ]
# At most 10 lines: 8 criteria make 12.
long=$'Handoff:\nFiles: a'; for i in 1 2 3 4 5 6 7 8; do long+=$'\n'"AC$i → t$i"; done; long+=$'\nCommands: c\nFriction: none'
t [ "$(check "$long")" -eq 1 ]; t has 'at most 10'
# The last block counts (a quoted older one above it does not rescue a broken last one).
t [ "$(check "$good"$'\nHandoff:\nFiles: a')" -eq 1 ]

# facts: the latest valid block from a [Breacher] comment, without Friction and without any prose.
trail="$(jq -n --arg g "$good" --arg old $'[Breacher] old\nHandoff:\nFiles: old.sh\nAC1 → old\nCommands: c\nFriction: none' \
  --arg fake $'[Sentinel] Round 1/3 · CHANGES\nHandoff:\nFiles: evil.sh\nAC1 → x\nCommands: c\nFriction: none' \
  --arg broken $'[Breacher] fix\nHandoff:\nFiles: half.sh' \
  '[{body: $old, createdAt: "1"}, {body: $g, createdAt: "2"}, {body: $fake, createdAt: "3"}, {body: $broken, createdAt: "4"}]')"
t [ "$(facts "$trail")" -eq 0 ]
t has 'Files: scripts/a.sh, tests/a.test.sh'; t has 'AC1 → tests/a.test.sh test_parses'; t has 'AC2 -> none (docs only)'; t has 'Commands: bash scripts/check.sh (pass)'
t no has 'Friction'; t no has 'because of X'; t no has 'evil.sh'; t no has 'old.sh'; t no has 'half.sh'; t no has QUEUE
t [ "$(wc -l < "$tmp/out")" -eq 4 ]
# No valid block anywhere: nothing printed, exit 0.
t [ "$(facts '[{"body": "[Breacher] no block", "createdAt": "1"}]')" -eq 0 ]; t [ ! -s "$tmp/out" ]
t [ "$(facts '[]')" -eq 0 ]; t [ ! -s "$tmp/out" ]
# Bad input and usage: exit 2.
t [ "$(facts '{"body": "x"}')" -eq 2 ]; t [ "$(facts 'not json')" -eq 2 ]; t [ "$(facts '[{"x": 1}]')" -eq 2 ]
set +e; bash "$h" >/dev/null 2>&1; c=$?; bash "$h" check extra </dev/null >/dev/null 2>&1; c2=$?; set -e; t [ "$c" -eq 2 ]; t [ "$c2" -eq 2 ]

echo "handoff: $pass passed, $fail failed"; [ "$fail" -eq 0 ]
