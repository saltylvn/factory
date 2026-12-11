#!/usr/bin/env bash
# Tests for skills/status-report/scripts/status-report-github.sh with a stubbed gh. Usage: bash tests/status-report-github.test.sh
set -euo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
script="$here/skills/status-report/scripts/status-report-github.sh"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin"
cat > "$tmp/bin/gh" <<'STUB'
#!/usr/bin/env bash
# Stub: emit fixture JSON per repo; fail for "o/broken"; record every call.
echo "$*" >> "$STUB_LOG"
if [[ "${1:-}" == api ]]; then   # a job lookup (GET only): job 501 never ran a step, 502 ran seven, anything else is unreadable
  case "$2" in repos/o/billing/actions/jobs/501) echo 0 ;; repos/o/billing/actions/jobs/502) echo 7 ;; *) exit 1 ;; esac; exit 0
fi
repo=""; while [[ $# -gt 0 ]]; do [[ "$1" == "-R" ]] && repo="$2"; shift; done
case "$repo" in
  o/green) echo '[{"number":1,"title":"Add thing","url":"u1","isDraft":false,"reviewDecision":"APPROVED","statusCheckRollup":[{"__typename":"CheckRun","status":"COMPLETED","conclusion":"SUCCESS"}]}]' ;;
  o/mixed) echo '[{"number":2,"title":"Broken","url":"u2","isDraft":false,"reviewDecision":"","statusCheckRollup":[{"__typename":"CheckRun","status":"COMPLETED","conclusion":"SUCCESS"},{"__typename":"CheckRun","status":"COMPLETED","conclusion":"FAILURE"}]},
                  {"number":3,"title":"Running","url":"u3","isDraft":true,"reviewDecision":"CHANGES_REQUESTED","statusCheckRollup":[{"__typename":"CheckRun","status":"IN_PROGRESS","conclusion":""}]},
                  {"number":4,"title":"Legacy status","url":"u4","isDraft":false,"reviewDecision":"","statusCheckRollup":[{"__typename":"StatusContext","state":"ERROR"}]},
                  {"number":5,"title":"No CI","url":"u5","isDraft":false,"reviewDecision":"","statusCheckRollup":[]}]' ;;
  o/billing) echo '[{"number":6,"title":"Never ran","url":"u6","isDraft":false,"reviewDecision":"","statusCheckRollup":[{"__typename":"CheckRun","status":"COMPLETED","conclusion":"FAILURE","detailsUrl":"https://github.com/o/billing/actions/runs/9/job/501"}]},
                    {"number":7,"title":"Real failure","url":"u7","isDraft":false,"reviewDecision":"","statusCheckRollup":[{"__typename":"CheckRun","status":"COMPLETED","conclusion":"FAILURE","detailsUrl":"https://github.com/o/billing/actions/runs/9/job/502"}]},
                    {"number":8,"title":"Unreadable job","url":"u8","isDraft":false,"reviewDecision":"","statusCheckRollup":[{"__typename":"CheckRun","status":"COMPLETED","conclusion":"FAILURE","detailsUrl":"https://github.com/o/billing/actions/runs/9/job/999"}]}]' ;;
  o/empty) echo '[]' ;;
  o/broken) echo "GraphQL: Could not resolve to a Repository" >&2; exit 1 ;;
esac
STUB
chmod +x "$tmp/bin/gh"
export PATH="$tmp/bin:$PATH" STUB_LOG="$tmp/calls.log"
printf '# comment\n\nG\to/green\t.\t-\tready\nM\to/mixed\tp/m\t-\tready\nE\to/empty\tp/e\t-\tdraft\nB\to/broken\tp/b\t-\tready\nL\to/billing\tp/l\t-\tready\n' > "$tmp/projects.tsv"
out="$(bash "$script" "$tmp/projects.tsv")"; code=$?
pass=0; fail=0
t() { if "$@"; then pass=$((pass+1)); else echo "  FAIL: $*"; fail=$((fail+1)); fi; }
has() { grep -qF -- "$1" <<<"$out"; }

t [ "$code" -eq 0 ]
t has "o/green #1 Add thing | CI pass | approved | u1"
t has "o/mixed #2 Broken | CI FAIL | - | u2"
t has "o/mixed #3 Running | CI pending | changes requested | draft | u3"
t has "o/mixed #4 Legacy status | CI FAIL | - | u4"
t has "o/mixed #5 No CI | CI none | - | u5"
t has "o/broken | unavailable"
t [ "$(grep -c 'o/empty' <<<"$out")" -eq 0 ]
t has "o/billing #6 Never ran | CI unavailable (never ran: billing or runner) | - | u6"
t has "o/billing #7 Real failure | CI FAIL | - | u7"
t has "o/billing #8 Unreadable job | CI FAIL | - | u8"
t has "open PRs: 8 · CI failing: 4 · repos unavailable: 1"
# read-only: every gh call is a "pr list" or a GET job lookup
t [ "$(grep -vc '^pr list \|^api repos/o/billing/actions/jobs/[0-9]* --jq' "$STUB_LOG" || true)" -eq 0 ]
set +e; bash "$script" "$tmp/missing.txt" >/dev/null 2>&1; t [ $? -eq 2 ]; set -e
echo "status-report-github: $pass passed, $fail failed"; [ "$fail" -eq 0 ]
