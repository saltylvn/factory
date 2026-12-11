#!/usr/bin/env bash
# Tests for scripts/migrate-linear-apply.sh (phase 6): turns the plan from migrate-linear-csv.py into GitHub issues
# through the Dispatcher's writer (skills/dispatch/scripts/queue-github-write.sh). The writer here is a stub in a
# throwaway checkout, so nothing reaches GitHub. Usage: bash tests/migrate-linear-apply.test.sh
set -euo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
command -v python3 >/dev/null || { echo "migrate-linear-apply: python3 not found, skipped"; exit 0; }
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
t() { if "$@"; then pass=$((pass+1)); else echo "  FAIL: ${FUNCNAME[1]:-}: $*"; fail=$((fail+1)); fi; }

# A throwaway checkout: the scripts under test, and a stub where the real writer would be.
fr="$tmp/fr"; mkdir -p "$fr/scripts" "$fr/skills/dispatch/scripts" "$tmp/state"
cp "$here/scripts/migrate-linear-apply.sh" "$here/scripts/migrate-linear-csv.py" "$fr/scripts/" 2>/dev/null || true
# The writer stub: logs every call and its stdin; `create` keeps one id per key, like the real one (idempotent);
# STUB_FAIL_ON=<glob> fails the calls whose arguments match it; STUB_BAD_ID=1 answers create with a bad id.
cat > "$fr/skills/dispatch/scripts/queue-github-write.sh" <<EOF
#!/usr/bin/env bash
echo "REAL \$*" >> "$tmp/real.log"
exit 8
EOF
cat > "$tmp/stub.sh" <<EOF
#!/usr/bin/env bash
echo "\$*" >> "$tmp/calls.log"
if [ -n "\${STUB_FAIL_ON:-}" ]; then case "\$*" in \$STUB_FAIL_ON) echo "stub: failed" >&2; exit 8 ;; esac; fi
case "\$1" in
  setup) echo ok ;;
  create) /bin/cat > "$tmp/payload-\${2//[:]/_}.json"
          [ -z "\${STUB_BAD_ID:-}" ] || { echo "oops"; exit 0; }
          f="$tmp/state/\${2//[:]/_}"
          [ -e "\$f" ] || { n=\$(( \$(ls "$tmp/state" | wc -l) + 100 )); echo "GH-\$n" > "\$f"; }
          /bin/cat "\$f" ;;
  block)  echo linked ;;
  *) exit 2 ;;
esac
EOF
chmod +x "$fr/skills/dispatch/scripts/queue-github-write.sh" "$tmp/stub.sh"
export FACTORY_TESTING=1 QUEUE_WRITER="$tmp/stub.sh"

printf 'Factory\tsaltylvn/the-factory\t.\t-\tready\t-\nWar Room\tsaltylvn/the-war-room\tprojects/war-room\t-\tready\t-\n' > "$tmp/projects.tsv"
python3 -I - "$tmp/in.csv" <<'EOF'
import csv, sys
head = ["ID","Team","Title","Description","Status","Estimate","Priority","Project ID","Project","Creator","Assignee","Labels","Created","Project Milestone","Related to","Blocked by"]
rows = [
 ["SLTY-10","t","First","Body one","Todo","","High","","Factory","","","agent-ok","2026-12-01T10:00:00.000Z","v1","",""],
 ["SLTY-12","t","Second","Body two","Backlog","","No priority","","War Room","","","","2026-12-02T10:00:00.000Z","","","SLTY-10"],
 ["SLTY-13","t","Third","Body three","Todo","","No priority","","Factory","","","","2026-12-03T10:00:00.000Z","","","SLTY-10, SLTY-12"],
 ["SLTY-14","t","Old","Done","Done","","No priority","","Factory","","","","2026-12-03T10:00:00.000Z","","",""],
]
with open(sys.argv[1], "w", newline="", encoding="utf-8-sig") as f:
    w = csv.writer(f, lineterminator="\n"); w.writerow(head); w.writerows(rows)
EOF
ap="$fr/scripts/migrate-linear-apply.sh"
reset() { rm -rf "$tmp/calls.log" "$tmp/real.log" "$tmp"/payload-* "$tmp/state"; mkdir -p "$tmp/state"; unset STUB_FAIL_ON STUB_BAD_ID; }
go() { rc=0; bash "$ap" "$tmp/in.csv" "$tmp/projects.tsv" "$@" >"$tmp/out" 2>"$tmp/err" || rc=$?; }
calls() { [ -e "$tmp/calls.log" ] && cat "$tmp/calls.log" || true; }

test_without_apply_it_only_prints_and_never_calls_the_writer() { reset; go
  t [ "$rc" -eq 0 ]; t [ ! -e "$tmp/calls.log" ]; t [ ! -e "$tmp/real.log" ]
  t grep -q '^dry run: 3 issues, 3 blocker links; nothing was written$' "$tmp/out"; }

test_apply_sets_up_then_creates_in_order_then_links() { reset; go --apply
  t [ "$rc" -eq 0 ]
  t [ "$(calls | awk '{print $1}' | tr '\n' ' ')" = "setup create create create block block block " ]
  t [ "$(calls | grep '^create' | tr '\n' '|')" = "create linear:SLTY-10|create linear:SLTY-12|create linear:SLTY-13|" ]
  t [ "$(calls | grep '^block' | tr '\n' '|')" = "block GH-101 GH-100|block GH-102 GH-100|block GH-102 GH-101|" ]; }

test_the_map_is_printed_as_tsv_and_only_at_the_end() { reset; go --apply
  t [ "$(cat "$tmp/out")" = "$(printf 'SLTY-10\tGH-100\nSLTY-12\tGH-101\nSLTY-13\tGH-102')" ]; }

test_the_create_payload_has_title_body_labels_and_milestone_only() { reset; go --apply
  p="$tmp/payload-linear_SLTY-10.json"
  t [ "$(jq -r 'keys | join(",")' "$p")" = "body,labels,milestone,title" ]
  t [ "$(jq -r '.title' "$p")" = "First" ]; t [ "$(jq -r '.milestone' "$p")" = "v1" ]
  t [ "$(jq -r '.labels | join(",")' "$p")" = "state:todo,project:Factory,priority:high,agent-ok" ]
  t [ "$(jq -r '.body | contains("Body one") and contains("Migrated from Linear SLTY-10")' "$p")" = true ]
  p2="$tmp/payload-linear_SLTY-12.json"; t [ "$(jq -r 'keys | join(",")' "$p2")" = "body,labels,title" ]; }   # no milestone: the key is left out

test_a_second_run_gives_the_same_map_and_no_new_ids() { reset; go --apply; first="$(cat "$tmp/out")"; go --apply
  t [ "$rc" -eq 0 ]; t [ "$(cat "$tmp/out")" = "$first" ]; t [ "$(ls "$tmp/state" | wc -l | tr -d ' ')" = 3 ]; }

test_a_failed_create_stops_with_nothing_on_stdout_and_no_links() { reset; STUB_FAIL_ON='create linear:SLTY-12' go --apply
  t [ "$rc" -eq 8 ]; t [ ! -s "$tmp/out" ]; t [ -z "$(calls | grep '^block' || true)" ]
  t [ -z "$(calls | grep 'SLTY-13' || true)" ]; }   # it does not go on past the failure

test_a_rerun_after_a_failure_finishes_the_job_without_duplicates() { reset; STUB_FAIL_ON='create linear:SLTY-12' go --apply
  unset STUB_FAIL_ON; go --apply
  t [ "$rc" -eq 0 ]; t [ "$(wc -l < "$tmp/out" | tr -d ' ')" = 3 ]; t [ "$(ls "$tmp/state" | wc -l | tr -d ' ')" = 3 ]; }

test_a_failed_link_exits_8_with_nothing_on_stdout() { reset; STUB_FAIL_ON='block GH-102 GH-101' go --apply
  t [ "$rc" -eq 8 ]; t [ ! -s "$tmp/out" ]; }

test_a_bad_id_from_the_writer_is_a_failure() { reset; STUB_BAD_ID=1 go --apply
  t [ "$rc" -eq 8 ]; t [ ! -s "$tmp/out" ]; t [ -z "$(calls | grep '^block' || true)" ]; }

test_a_failed_setup_creates_nothing() { reset; STUB_FAIL_ON='setup*' go --apply
  t [ "$rc" -eq 8 ]; t [ -z "$(calls | grep '^create' || true)" ]; }

test_a_plan_problem_calls_nothing_and_exits_1() { reset; printf 'Factory\tsaltylvn/the-factory\t.\t-\tready\t-\n' > "$tmp/projects.tsv"; go --apply
  t [ "$rc" -eq 1 ]; t [ ! -e "$tmp/calls.log" ]; t [ ! -s "$tmp/out" ]
  printf 'Factory\tsaltylvn/the-factory\t.\t-\tready\t-\nWar Room\tsaltylvn/the-war-room\tprojects/war-room\t-\tready\t-\n' > "$tmp/projects.tsv"; }

test_skip_is_passed_to_the_plan() { reset; go --apply --skip SLTY-12
  t [ "$rc" -eq 0 ]; t [ "$(wc -l < "$tmp/out" | tr -d ' ')" = 2 ]; t [ "$(calls | grep -c '^block')" = 1 ]; }

test_backlog_is_passed_to_the_plan() { reset; go --apply --backlog SLTY-13
  t [ "$rc" -eq 0 ]; t [ "$(jq -r '.labels[0]' "$tmp/payload-linear_SLTY-13.json")" = "state:backlog" ]
  t [ "$(jq -r '.labels[0]' "$tmp/payload-linear_SLTY-10.json")" = "state:todo" ]; }

test_unknown_arguments_are_a_usage_error() { reset; go --apply --force; t [ "$rc" -eq 2 ]; t [ ! -e "$tmp/calls.log" ]
  rc=0; bash "$ap" "$tmp/in.csv" >/dev/null 2>&1 || rc=$?; t [ "$rc" -eq 2 ]; }

test_the_writer_override_is_ignored_unless_testing() { reset; rc=0
  env -u FACTORY_TESTING bash "$ap" "$tmp/in.csv" "$tmp/projects.tsv" --apply >"$tmp/out" 2>"$tmp/err" || rc=$?
  t [ "$rc" -ne 0 ]; t [ ! -e "$tmp/calls.log" ]; t [ -e "$tmp/real.log" ]; }   # it used the checkout's own writer, not the override

for f in $(declare -F | awk '/ test_/{print $3}'); do "$f"; done
echo "migrate-linear-apply: $pass passed, $fail failed"; [ "$fail" -eq 0 ]
