#!/usr/bin/env bash
# Tests for scripts/migrate-linear-csv.py (phase 6): the dry-run list and the JSON plan for moving open Linear tickets to
# GitHub issues. The CSV here is made up (nothing from the real export). The tool reads files and prints; it makes no
# network call, which the last test checks only by grepping the script for network, process and eval imports (it does
# not run the tool without a network). Usage: bash tests/migrate-linear-csv.test.sh
set -euo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
py="$here/scripts/migrate-linear-csv.py"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
t() { if "$@"; then pass=$((pass+1)); else echo "  FAIL: ${FUNCNAME[1]:-}: $*"; fail=$((fail+1)); fi; }
command -v python3 >/dev/null || { echo "migrate-linear-csv: python3 not found, skipped"; exit 0; }

printf 'Factory\tsaltylvn/the-factory\t.\t-\tready\t-\nWar Room\tsaltylvn/the-war-room\tprojects/war-room\t-\tready\t-\n' > "$tmp/projects.tsv"
HEAD='ID,Team,Title,Description,Status,Estimate,Priority,Project ID,Project,Creator,Assignee,Labels,Created,Project Milestone,Related to,Blocked by'
# row <id> <title> <description> <status> <priority> <project> <labels> <milestone> <related> <blocked>
row() { python3 -I - "$@" <<'EOF'
import csv, sys
i, title, desc, status, prio, proj, labels, ms, rel, blk = sys.argv[1:11]
w = csv.writer(sys.stdout, lineterminator="\n", quoting=csv.QUOTE_ALL)   # quote every field, so a CR or LF inside one survives the round trip
w.writerow([i, "team", title, desc, status, "", prio, "", proj, "someone", "", labels, "2026-12-01T10:00:00.000Z", ms, rel, blk])
EOF
}
mk() { { printf '\xef\xbb\xbf%s\n' "$HEAD"; cat; } > "$tmp/in.csv"; }   # the export starts with a BOM; the tool must strip it (a BOM left in would rename the first column)
run() { rc=0; python3 -I "$py" "$1" "$tmp/in.csv" "$tmp/projects.tsv" "${@:2}" >"$tmp/out" 2>"$tmp/err" || rc=$?; }
plan() { run plan "$@"; }
j() { jq -r "$1" "$tmp/out"; }

base() {
  {
    row SLTY-10 'First ticket' $'Line one, with a comma\n"quoted" line\n$(touch '"$tmp"'/pwned) `touch '"$tmp"'/pwned2`' Todo High Factory 'agent-ok, Feature, Planner' 'Factory v1 ready' 'SLTY-11' ''
    row SLTY-12 'Blocked ticket' 'Body' Backlog 'No priority' 'War Room' 'ui,human' '' '' 'SLTY-10, SLTY-99, SLTY-11'
    row SLTY-11 'Done one' 'Already done' Done 'No priority' Factory '' '' '' ''
    row SLTY-13 'Gone' 'Canceled one' Canceled 'No priority' Factory '' '' '' ''
  } | mk
}

test_the_plan_has_one_issue_per_open_ticket_in_linear_order() { base; plan
  t [ "$rc" -eq 0 ]; t [ "$(j 'length')" = 2 ]
  t [ "$(j '[.[].linear_id] | join(",")')" = "SLTY-10,SLTY-12" ]; }

test_the_key_is_the_linear_id() { base; plan; t [ "$(j '.[0].key')" = "linear:SLTY-10" ]; }

test_closed_tickets_are_not_migrated_and_are_counted() { base; run table
  t grep -q '2 open Linear tickets' "$tmp/out"; t grep -q '1 Canceled, 1 Done' "$tmp/out"; }

test_labels_carry_state_project_priority_and_the_useful_linear_labels() { base; plan
  t [ "$(j '.[0].labels | join(",")')" = "state:todo,project:Factory,priority:high,agent-ok,feature" ]
  t [ "$(j '.[1].labels | join(",")')" = "state:backlog,project:War Room,human,ui" ]; }   # No priority -> no label; Planner dropped

test_blockers_link_open_tickets_only() { base; plan
  t [ "$(j '.[1].blocked_by | join(",")')" = "SLTY-10" ]      # SLTY-11 is done and SLTY-99 is unknown: both block nothing
  t [ "$(j '.[0].blocked_by | length')" = 0 ]; }

test_the_body_keeps_the_description_and_a_footer_with_the_original_facts() { base; plan
  t [ "$(j '.[0].body | contains("Line one, with a comma")')" = true ]
  t [ "$(j '.[0].body | contains("\"quoted\" line")')" = true ]
  t [ "$(j '.[0].body | contains("Migrated from Linear SLTY-10 (created 2026-12-01")')" = true ]
  t [ "$(j '.[0].body | contains("Linear labels: agent-ok, Feature, Planner")')" = true ]
  t [ "$(j '.[1].body | contains("Blocked by in Linear: SLTY-10, SLTY-99, SLTY-11")')" = true ]
  t [ "$(j '.[0].body | contains("Related to in Linear: SLTY-11")')" = true ]; }

test_description_text_is_data_never_run() { base; plan
  t [ ! -e "$tmp/pwned" ]; t [ ! -e "$tmp/pwned2" ]
  t [ "$(j '.[0].body | contains("$(touch")')" = true ]; }

test_milestone_is_kept_or_null() { base; plan
  t [ "$(j '.[0].milestone')" = "Factory v1 ready" ]; t [ "$(j '.[1].milestone')" = "null" ]; }

test_a_title_with_a_line_break_becomes_one_line() {
  { row SLTY-20 $'Two\nlines  here' 'b' Todo 'No priority' Factory '' '' '' ''; } | mk; plan
  t [ "$rc" -eq 0 ]; t [ "$(j '.[0].title')" = "Two lines here" ]; }

test_a_project_outside_the_registry_is_a_problem_and_no_plan_is_printed() {
  { row SLTY-21 'T' 'b' Todo 'No priority' 'job-hunt' '' '' '' ''; } | mk; plan
  t [ "$rc" -eq 1 ]; t [ ! -s "$tmp/out" ]; t grep -q "SLTY-21: project 'job-hunt' is not a row" "$tmp/err"; }

test_the_table_lists_problems_and_exits_1() {
  { row SLTY-21 'T' 'b' Todo 'No priority' 'job-hunt' '' '' '' ''; } | mk; run table
  t [ "$rc" -eq 1 ]; t grep -q 'Problems: 1' "$tmp/out"; }

test_an_unknown_status_is_a_problem() {
  { row SLTY-22 'T' 'b' Triage 'No priority' Factory '' '' '' ''; } | mk; plan
  t [ "$rc" -eq 1 ]; t grep -q "SLTY-22: unknown status 'Triage'" "$tmp/err"; }

test_a_title_that_is_too_long_is_a_problem() {
  { row SLTY-23 "$(head -c 257 /dev/zero | tr '\0' x)" 'b' Todo 'No priority' Factory '' '' '' ''; } | mk; plan
  t [ "$rc" -eq 1 ]; t grep -q 'SLTY-23: title' "$tmp/err"; }

test_a_body_that_is_too_long_is_a_problem() {
  { row SLTY-24 'T' "$(head -c 60001 /dev/zero | tr '\0' y)" Todo 'No priority' Factory '' '' '' ''; } | mk; plan
  t [ "$rc" -eq 1 ]; t grep -q 'SLTY-24: body' "$tmp/err"; }

test_a_label_the_writer_would_refuse_is_a_problem() {
  printf 'Bad/Name\tsaltylvn/x\t.\t-\tready\t-\n' >> "$tmp/projects.tsv"
  { row SLTY-25 'T' 'b' Todo 'No priority' 'Bad/Name' '' '' '' ''; } | mk; plan
  t [ "$rc" -eq 0 ]; t [ "$(j '.[0].labels[1]')" = "project:Bad/Name" ]   # slash is allowed by the writer's label rule
  { row SLTY-26 'T' 'b' Todo 'No priority' 'Bad<>' '' '' '' ''; } | mk
  printf 'Bad<>\tsaltylvn/x\t.\t-\tready\t-\n' >> "$tmp/projects.tsv"; plan
  t [ "$rc" -eq 1 ]; t grep -q "SLTY-26: label 'project:Bad<>' is not allowed" "$tmp/err"; }

test_skip_leaves_a_ticket_out_and_drops_blockers_on_it() { base; plan --skip SLTY-10
  t [ "$rc" -eq 0 ]; t [ "$(j '[.[].linear_id] | join(",")')" = "SLTY-12" ]; t [ "$(j '.[0].blocked_by | length')" = 0 ]
  run table --skip SLTY-10; t grep -q '1 skipped by request' "$tmp/out"; }

test_skip_with_a_name_that_is_not_an_open_ticket_is_a_problem() { base
  plan --skip SLTY-11; t [ "$rc" -eq 1 ]; t [ ! -s "$tmp/out" ]; t grep -q 'SLTY-11: --skip names no open ticket' "$tmp/err"   # done, so nothing to skip
  plan --skip SLTY-999; t [ "$rc" -eq 1 ]; }

test_a_malformed_skip_is_a_usage_error() { base
  plan --skip 'not an id'; t [ "$rc" -eq 2 ]; plan --skip ''; t [ "$rc" -eq 2 ]; plan --skip; t [ "$rc" -eq 2 ]; plan --only SLTY-10; t [ "$rc" -eq 2 ]; }

test_backlog_moves_a_ticket_to_state_backlog_and_says_so() { base; plan --backlog SLTY-10
  t [ "$rc" -eq 0 ]; t [ "$(j '.[0].labels[0]')" = "state:backlog" ]; t [ "$(j '.[0].state')" = "Backlog" ]
  t [ "$(j '.[0].body | contains("Deferred to backlog on migration (was Todo in Linear)")')" = true ]
  t [ "$(j '.[1].labels[0]')" = "state:backlog" ]; t [ "$(j '.[1].body | contains("Deferred")')" = false ]   # SLTY-12 was Backlog already: untouched
  run table --backlog SLTY-10; t grep -q 'Backlog' "$tmp/out"; }

test_backlog_and_skip_work_together_in_any_order() { base; plan --backlog SLTY-12 --skip SLTY-10
  t [ "$rc" -eq 0 ]; t [ "$(j 'length')" = 1 ]; plan --skip SLTY-10 --backlog SLTY-12; t [ "$rc" -eq 0 ]; t [ "$(j 'length')" = 1 ]; }

test_backlog_with_a_name_that_is_not_an_open_ticket_or_is_also_skipped_is_a_problem() { base
  plan --backlog SLTY-11; t [ "$rc" -eq 1 ]; t [ ! -s "$tmp/out" ]; t grep -q 'SLTY-11: --backlog names no open ticket' "$tmp/err"
  plan --backlog SLTY-10 --skip SLTY-10; t [ "$rc" -eq 1 ]; t grep -q 'SLTY-10: in both --skip and --backlog' "$tmp/err"; }

test_a_malformed_backlog_is_a_usage_error() { base
  plan --backlog 'x y'; t [ "$rc" -eq 2 ]; plan --backlog; t [ "$rc" -eq 2 ]; plan --backlog SLTY-10 --backlog SLTY-12; t [ "$rc" -eq 2 ]; }

test_usage_errors_exit_2() {
  rc=0; python3 -I "$py" >/dev/null 2>&1 || rc=$?; t [ "$rc" -eq 2 ]
  rc=0; python3 -I "$py" apply "$tmp/in.csv" "$tmp/projects.tsv" >/dev/null 2>&1 || rc=$?; t [ "$rc" -eq 2 ]
  rc=0; python3 -I "$py" plan "$tmp/in.csv" >/dev/null 2>&1 || rc=$?; t [ "$rc" -eq 2 ]; }

test_a_milestone_with_a_control_character_is_a_problem_and_no_plan_is_printed() {   # the writer refuses CR (and any control character); better to stop here than partway through --apply
  for ms in $'v1\nv2' $'v1\rv2' $'v1\tv2' $'v1\x01v2' $'v1\x7fv2' $'v1\xc2\x85v2'; do
    { row SLTY-27 'T' 'b' Todo 'No priority' Factory '' "$ms" '' ''; } | mk; plan
    t [ "$rc" -eq 1 ]; t [ ! -s "$tmp/out" ]; t grep -q 'SLTY-27: milestone title' "$tmp/err"
  done
  { row SLTY-27 'T' 'b' Todo 'No priority' Factory '' 'v1 ready' '' ''; } | mk; plan; t [ "$rc" -eq 0 ]; }

test_a_file_that_cannot_be_read_ends_in_one_clear_line_and_no_plan() {
  base   # a good export and registry, so each failure below is the file under test
  printf 'ID,Title\nSECRET-ROW,\xff\xfe\n' > "$tmp/bad-utf8.csv"
  python3 -I -c 'import sys; sys.stdout.write("ID,Title\nSECRET-ROW,\"" + "z" * 200000 + "\"\n")' > "$tmp/huge-field.csv"   # past the csv field limit
  mkdir "$tmp/adir"
  for sub in plan table; do
    for f in "$tmp/nope.csv" "$tmp/adir" "$tmp/bad-utf8.csv" "$tmp/huge-field.csv"; do
      rc=0; python3 -I "$py" "$sub" "$f" "$tmp/projects.tsv" >"$tmp/out" 2>"$tmp/err" || rc=$?
      t [ "$rc" -eq 1 ]; t [ ! -s "$tmp/out" ]; t [ "$(wc -l < "$tmp/err" | tr -d ' ')" = 1 ]
      t grep -q '^cannot read the export: ' "$tmp/err"
      t [ -z "$(grep -E 'Traceback|SECRET|zzzz' "$tmp/err" || true)" ]   # no traceback, no file contents
    done
  done
  rc=0; python3 -I "$py" plan "$tmp/in.csv" "$tmp/nope.tsv" >"$tmp/out" 2>"$tmp/err" || rc=$?   # the registry too
  t [ "$rc" -eq 1 ]; t [ ! -s "$tmp/out" ]; t [ "$(wc -l < "$tmp/err" | tr -d ' ')" = 1 ]; t grep -q '^cannot read the project registry: ' "$tmp/err"; }

test_a_duplicate_open_ticket_id_is_a_problem_but_a_closed_twin_is_not() {
  { row SLTY-30 'One' 'b' Todo 'No priority' Factory '' '' '' ''
    row SLTY-30 'Two' 'b' Backlog 'No priority' Factory '' '' '' ''
    row SLTY-30 'Three' 'b' Todo 'No priority' Factory '' '' '' ''; } | mk; plan
  t [ "$rc" -eq 1 ]; t [ ! -s "$tmp/out" ]; t [ "$(grep -c '^duplicate ticket id SLTY-30$' "$tmp/err")" = 1 ]   # once, however many copies
  { row SLTY-31 'Open' 'b' Todo 'No priority' Factory '' '' '' ''
    row SLTY-31 'Old' 'b' Done 'No priority' Factory '' '' '' ''; } | mk; plan
  t [ "$rc" -eq 0 ]; t [ "$(j 'length')" = 1 ]; }

test_a_ticket_that_lists_itself_as_a_blocker_gets_no_blocker_pair() {
  { row SLTY-40 'Self and other' 'b' Todo 'No priority' Factory '' '' '' 'SLTY-40, SLTY-41'
    row SLTY-41 'Only self' 'b' Todo 'No priority' Factory '' '' '' 'SLTY-41'; } | mk; plan
  t [ "$rc" -eq 0 ]; t [ "$(j '.[0].blocked_by | join(",")')" = "SLTY-41" ]; t [ "$(j '.[1].blocked_by | length')" = 0 ]
  t [ "$(j '.[0].body | contains("Blocked by in Linear: SLTY-40, SLTY-41")')" = true ]   # the footer still says what Linear had
  run table; t grep -q 'Blocker links to create: 1' "$tmp/out"; }

test_the_script_never_touches_the_network() {
  t [ "$(grep -cE 'import (urllib|http|socket|requests|subprocess|os)|__import__|eval\(|exec\(' "$py")" -eq 0 ]; }

for f in $(declare -F | awk '/ test_/{print $3}'); do "$f"; done
echo "migrate-linear-csv: $pass passed, $fail failed"; [ "$fail" -eq 0 ]
