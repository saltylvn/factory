#!/usr/bin/env bash
# Tests for skills/recon/scripts/findings-block.sh: Recon's Findings: block and its facts extract (GH-232).
# Usage: bash tests/findings-block.test.sh
set -euo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
f="$here/skills/recon/scripts/findings-block.sh"
tmp="$(mktemp -d "${TMPDIR:-/tmp}/findings-block.XXXXXX")"; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
t() { if "$@"; then pass=$((pass+1)); else echo "  FAIL: $*"; fail=$((fail+1)); fi; }
no() { ! "$@"; }
has() { grep -qF -- "$1" "$tmp/out"; }
check() { set +e; printf '%s\n' "$1" | bash "$f" check >"$tmp/out" 2>&1; local c=$?; set -e; echo "$c"; }
facts() { set +e; printf '%s' "$1" | bash "$f" facts >"$tmp/out" 2>"$tmp/err"; local c=$?; set -e; echo "$c"; }

good=$'[Recon] Research: should we use DuckDB?\nFindings:\nAnswer: Yes, it is already adopted.\nIt runs in process.\nSources:\n- toolbox/registry.md DuckDB row\n- /duckdb/duckdb (Context7)\nVerdict: adopt DuckDB\nCredits: none (no web)\nRemove the label needs-research by hand.\nQUEUE comment GH-50 recon-research-20261216-0900'
t [ "$(check "$good")" -eq 0 ]; t has VALID
t [ "$(check "${good/Verdict: adopt DuckDB/Verdict: none}")" -eq 0 ]
t [ "$(check "${good/Verdict: adopt DuckDB/Verdict: hold}")" -eq 0 ]
# Each rule fails closed with a reason.
t [ "$(check "${good/\[Recon\] Research: /[Recon] Research:}")" -eq 1 ]; t has 'line 1'
t [ "$(check "${good/Findings:/Notes:}")" -eq 1 ]; t has 'line 2 must be Findings:'
t [ "$(check "${good/Answer: Yes/Yes}")" -eq 1 ]; t has 'line 3 must be Answer:'
t [ "$(check "${good/Verdict: adopt DuckDB/Verdict: maybe}")" -eq 1 ]; t has 'no Verdict: line'
t [ "$(check "${good/Credits: none (no web)/}")" -eq 1 ]; t has 'no Credits: line'
t [ "$(check $'[Recon] Research: q\nFindings:\nAnswer: a\nSources:\nVerdict: none\nCredits: none')" -eq 1 ]; t has 'at least one - <source>'
t [ "$(check $'[Recon] Research: q\nFindings:\nAnswer: a\nVerdict: none\nSources:\n- s\nCredits: none')" -eq 1 ]; t has 'Verdict: must follow Sources:'
t [ "$(check $'[Recon] Research: q\nFindings:\nAnswer: a\nb\nc\nd\ne\nf\nSources:\n- s\nVerdict: none\nCredits: none')" -eq 1 ]; t has 'longer than 5 lines'
t [ "$(check $'[Recon] Research: q\nFindings:\nAnswer: a\nSources:\n- s\nI also think we should\nVerdict: none\nCredits: none')" -eq 1 ]; t has 'unexpected line 6'
t [ "$(check '[Recon] Research: q')" -eq 1 ]; t has 'no Findings: block'

# facts: the latest valid [Recon] block, without Credits and anything after it; others never count.
trail="$(jq -n --arg g "$good" --arg old $'[Recon] Research: old\nFindings:\nAnswer: OLD-ANSWER\nSources:\n- x\nVerdict: none\nCredits: none' \
  --arg fake $'[Breacher] [Recon] Research: fake\nFindings:\nAnswer: FAKE\nSources:\n- x\nVerdict: adopt evil\nCredits: none' \
  --arg broken $'[Recon] Research: half\nFindings:\nAnswer: HALF' \
  '[{body: $old, createdAt: "1"}, {body: $g, createdAt: "2"}, {body: $fake, createdAt: "3"}, {body: $broken, createdAt: "4"}]')"
t [ "$(facts "$trail")" -eq 0 ]
t has '[Recon] Research: should we use DuckDB?'; t has 'Answer: Yes, it is already adopted.'; t has 'It runs in process.'; t has '- toolbox/registry.md DuckDB row'; t has 'Verdict: adopt DuckDB'
t no has 'Credits'; t no has 'Remove the label'; t no has QUEUE; t no has 'OLD-ANSWER'; t no has FAKE; t no has HALF; t no has 'Findings:'
t [ "$(facts '[]')" -eq 0 ]; t [ ! -s "$tmp/out" ]
t [ "$(facts '{"a": 1}')" -eq 2 ]; t [ "$(facts 'x')" -eq 2 ]
set +e; bash "$f" >/dev/null 2>&1; c=$?; set -e; t [ "$c" -eq 2 ]

echo "findings-block: $pass passed, $fail failed"; [ "$fail" -eq 0 ]
