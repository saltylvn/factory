#!/usr/bin/env bash
# Tests for skills/status-report/scripts/needs-commander.sh. Usage: bash tests/status-report-digest.test.sh
set -euo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
nc="$here/skills/status-report/scripts/needs-commander.sh"
fx="$here/tests/fixtures/status-report/needs-commander.json"
pass=0; fail=0
t() { if "$@"; then pass=$((pass+1)); else echo "  FAIL: ${FUNCNAME[1]:-}: $*"; fail=$((fail+1)); fi; }
code() { set +e; bash "$nc" "$1" <<<"$2" >/dev/null 2>&1; c=$?; set -e; echo "$c"; }

test_section_oldest_first() {
  out="$(bash "$nc" section < "$fx")"
  t [ "$(sed -n 1p <<<"$out")" = "NEEDS COMMANDER (3)" ]
  t [ "$(sed -n 2p <<<"$out")" = "- SLTY-31 merge https://github.com/saltylvn/the-factory/pull/9 → rec: merge [Sentinel]" ]
  t [ "$(sed -n 3p <<<"$out")" = "- SLTY-12 scope: does the digest include bot PRs? → rec: no, keep it to decisions [Breacher]" ]
  t [ "$(sed -n 4p <<<"$out")" = "- SLTY-20 adopt zod 4? → rec: none given [Recon]" ]
  t [ "$(wc -l <<<"$out" | tr -d ' ')" -eq 4 ]
}
test_section_empty()      { t [ "$(bash "$nc" section <<<'[]')" = "NEEDS COMMANDER (0): none" ]; }
test_push_lists_ids()     { t [ "$(bash "$nc" push < "$fx")" = "3 decisions waiting: SLTY-31, SLTY-12, SLTY-20" ]; }
test_push_singular()      { t [ "$(bash "$nc" push <<<'[{"id":"SLTY-1","since":"2026-12-01T00:00:00Z","agent":"Sentinel","decision":"merge","recommended":"merge"}]')" = "1 decision waiting: SLTY-1" ]; }
test_push_silent_when_empty() { t [ -z "$(bash "$nc" push <<<'[]')" ]; t [ "$(code push '[]')" -eq 0 ]; }
test_push_caps_ids() {
  many="$(jq -cn '[range(1;8) | {id:"SLTY-\(.)", since:"2026-12-0\(.)T00:00:00Z", agent:"Breacher", decision:"d", recommended:"r"}]')"
  t [ "$(bash "$nc" push <<<"$many")" = "7 decisions waiting: SLTY-1, SLTY-2, SLTY-3, SLTY-4, SLTY-5, …" ]
}
test_push_exactly_cap_no_ellipsis() {
  five="$(jq -cn '[range(1;6) | {id:"SLTY-\(.)", since:"2026-12-0\(.)T00:00:00Z", agent:"Breacher", decision:"d", recommended:"r"}]')"
  t [ "$(bash "$nc" push <<<"$five")" = "5 decisions waiting: SLTY-1, SLTY-2, SLTY-3, SLTY-4, SLTY-5" ]
}
test_long_line_truncated() {
  long="$(jq -cn --arg d "$(printf 'x%.0s' {1..300})" '[{id:"SLTY-2", since:"2026-12-01T00:00:00Z", agent:"Breacher", decision:$d, recommended:"r"}]')"
  line="$(bash "$nc" section <<<"$long" | sed -n 2p)"; t [ "$(jq -Rr length <<<"$line")" -le 120 ]; t grep -q '…$' <<<"$line"
}
test_bad_json()     { t [ "$(code section 'nope')" -eq 2 ]; }
test_bad_id()       { t [ "$(code section '[{"id":"$(reboot)","since":"2026-12-01T00:00:00Z","agent":"x","decision":"d","recommended":"r"}]')" -eq 2 ]; }
test_bad_command()  { t [ "$(code nope '[]')" -eq 2 ]; }

for f in $(declare -F | awk '/ test_/{print $3}'); do "$f"; done
echo "status-report-digest: $pass passed, $fail failed"; [ "$fail" -eq 0 ]
