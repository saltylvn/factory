#!/usr/bin/env bash
# Tests for scripts/agent-metrics.sh with fixture transcripts (GH-180 part a). Usage: bash tests/agent-metrics.test.sh
set -euo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
m="$here/scripts/agent-metrics.sh"
tmp="$(mktemp -d "${TMPDIR:-/tmp}/agent-metrics.XXXXXX")"; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
t() { if "$@"; then pass=$((pass+1)); else echo "  FAIL: $*"; fail=$((fail+1)); fi; }
code_of() { set +e; HOME="$tmp/home" bash "$m" "$@" >"$tmp/out" 2>"$tmp/err"; local c=$?; set -e; echo "$c"; }
# row <agent>: that agent's TSV row from the last run.
row() { awk -F'\t' -v a="$1" '$1 == a' "$tmp/out"; }
# use <ts> <tool> [input cache_read cache_write]: one assistant line with one tool call and its usage.
use() { printf '{"type":"assistant","timestamp":"%s","message":{"content":[{"type":"text","text":"secret ticket text"},{"type":"tool_use","name":"%s","input":{}}],"usage":{"input_tokens":%s,"cache_read_input_tokens":%s,"cache_creation_input_tokens":%s}}}\n' "$1" "$2" "${3:-10}" "${4:-0}" "${5:-0}"; }
start() { printf '{"type":"user","timestamp":"%s","message":{"content":"brief"}}\n' "$1"; }
run_file() { local d="$1" id="$2" type="$3"; shift 3; mkdir -p "$d"; cat > "$d/agent-$id.jsonl"; [ "$type" = none ] || printf '{"agentType":"%s"}\n' "$type" > "$d/agent-$id.meta.json"; }

d="$tmp/s"
# Breacher run 1: 2 calls (Bash, Read) and 40 s before the first Edit; 3 calls; first request 100 + 5000 written to the cache.
{ start 2026-12-07T10:00:00.000Z; use 2026-12-07T10:00:05.5Z Bash 100 0 5000; use 2026-12-07T10:00:20Z Read 50 5000 0; use 2026-12-07T10:00:40Z Edit 50 5000 0; } | run_file "$d" b1 breacher
# Breacher run 2: Write is the first edit after 4 calls and 90 s; the timestamps carry an offset (+01:00).
{ start 2026-12-08T11:00:00+01:00; for i in 1 2 3 4; do use "2026-12-08T11:00:1${i}+01:00" Grep; done; use 2026-12-08T11:01:30+01:00 Write; } | run_file "$d" b2 breacher
# Breacher run 3: never edits (counts toward runs and calls, not toward the edit medians).
{ start 2026-12-09T09:00:00Z; use 2026-12-09T09:00:01Z Bash; } | run_file "$d" b3 breacher
# Sentinel: read-only, so the edit columns are "-".
{ start 2026-12-09T09:00:00Z; use 2026-12-09T09:00:02Z Read 200; use 2026-12-09T09:00:03Z Bash; } | run_file "$d" s1 sentinel
# No meta file: the type is "unknown".
{ start 2026-12-09T09:00:00Z; use 2026-12-09T09:00:02Z Read; } | run_file "$d" u1 none

t [ "$(code_of "$d")" -eq 0 ]
t grep -q $'^agent\truns\tedited\tcalls_to_edit_med' "$tmp/out"
t [ "$(row breacher | cut -f2,3)" = $'3\t2' ]
# Nearest rank over [2, 4]: median 2, p75 4; seconds [40, 90]: 40 and 90.
t [ "$(row breacher | cut -f4-7)" = $'2\t4\t40\t90' ]
# Calls [3, 5, 1]: median 3, p75 5.
t [ "$(row breacher | cut -f8,9)" = $'3\t5' ]
# First request tokens [5100, 10, 10]: median 10.
t [ "$(row breacher | cut -f10)" = "10" ]
t [ "$(row sentinel | cut -f3-7)" = $'0\t-\t-\t-\t-' ]
t [ "$(row sentinel | cut -f10,11)" = $'200\t0' ]
t [ "$(row unknown | cut -f2)" = "1" ]
# Rows are sorted by agent name, and no prompt or ticket text is ever printed.
t [ "$(tail -n +2 "$tmp/out" | cut -f1 | paste -sd ' ' -)" = "breacher sentinel unknown" ]
no() { ! "$@"; }
t no grep -q 'secret ticket text\|brief' "$tmp/out"

# Cache share over every request of one type: breacher run 1 read 10000 of 15250 prompt tokens, the others 0 of 50.
t [ "$(code_of "$d")" -eq 0 ]
t [ "$(row breacher | cut -f11)" = "65" ]

# --since keeps runs that started on or after the date.
t [ "$(code_of --since 2026-12-08 "$d")" -eq 0 ]
t [ "$(row breacher | cut -f2,3)" = $'2\t1' ]

# Default folders: ~/.claude/projects/*/*/subagents; none at all prints only the header.
mkdir -p "$tmp/home/.claude/projects/p/sess"; cp -r "$d" "$tmp/home/.claude/projects/p/sess/subagents"
t [ "$(code_of)" -eq 0 ]
t [ "$(row breacher | cut -f2)" = "3" ]
rm -rf "$tmp/home/.claude"
t [ "$(code_of)" -eq 0 ]
t [ "$(wc -l < "$tmp/out" | tr -d ' ')" -eq 1 ]

# Fails closed: a transcript that is not JSON lines, a bad meta file, bad usage.
mkdir -p "$tmp/bad"; echo 'not json' > "$tmp/bad/agent-x.jsonl"
t [ "$(code_of "$tmp/bad")" -eq 2 ]
mkdir -p "$tmp/badmeta"; echo '{}' > "$tmp/badmeta/agent-y.jsonl"; echo 'nope' > "$tmp/badmeta/agent-y.meta.json"
t [ "$(code_of "$tmp/badmeta")" -eq 2 ]
t [ "$(code_of --since yesterday "$d")" -eq 2 ]
t [ "$(code_of --verbose)" -eq 2 ]
t [ "$(code_of "$tmp/missing")" -eq 2 ]

echo "agent-metrics: $pass passed, $fail failed"; [ "$fail" -eq 0 ]
