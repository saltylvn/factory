#!/usr/bin/env bash
# Tests for the deprecated /sitrep alias: its scripts forward to the status-report scripts.
# Usage: bash tests/sitrep-alias.test.sh
set -euo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
alias_sh="$here/skills/sitrep/scripts/sitrep-github.sh"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin"
# Stub gh: one PR for o/ok, failure for anything else.
cat > "$tmp/bin/gh" <<'STUB'
#!/usr/bin/env bash
repo=""; while [[ $# -gt 0 ]]; do [[ "$1" == "-R" ]] && repo="$2"; shift; done
[[ "$repo" == "o/ok" ]] || exit 1
echo '[{"number":7,"title":"T","url":"u7","isDraft":false,"reviewDecision":"","statusCheckRollup":[]}]'
STUB
chmod +x "$tmp/bin/gh"
export PATH="$tmp/bin:$PATH"
printf 'P\to/ok\t.\t-\tready\n' > "$tmp/projects.tsv"
pass=0; fail=0
t() { if "$@"; then pass=$((pass+1)); else echo "  FAIL: $*"; fail=$((fail+1)); fi; }

# Forwards args: same stdout as the new script for the same registry.
set +e
out="$(bash "$alias_sh" "$tmp/projects.tsv" 2>"$tmp/err")"; code=$?
set -e
want="$(bash "$here/skills/status-report/scripts/status-report-github.sh" "$tmp/projects.tsv" 2>/dev/null)"
t [ "$code" -eq 0 ]
t [ "$out" = "$want" ]
t grep -qF "o/ok #7 T | CI none | - | u7" <<<"$out"
# Exactly one deprecation line on stderr, naming the new script.
t [ "$(wc -l < "$tmp/err" | tr -d ' ')" -eq 1 ]
t grep -q 'deprecated.*status-report-github.sh' "$tmp/err"
# Forwards exit codes: missing registry is exit 2 in the new script.
set +e; bash "$alias_sh" "$tmp/missing.tsv" >/dev/null 2>&1; c=$?; set -e
t [ "$c" -eq 2 ]
# The alias is a thin exec, not a copy.
t grep -q '^exec ' "$alias_sh"
# needs-commander.sh alias (the morning scheduled task calls this path): stdin, args, exit codes.
nc_alias="$here/skills/sitrep/scripts/needs-commander.sh"
fx="$here/tests/fixtures/status-report/needs-commander.json"
set +e; out="$(bash "$nc_alias" push < "$fx" 2>"$tmp/err2")"; c=$?; set -e
t [ "$c" -eq 0 ]
t [ "$out" = "$(bash "$here/skills/status-report/scripts/needs-commander.sh" push < "$fx")" ]
t [ "$(wc -l < "$tmp/err2" | tr -d ' ')" -eq 1 ]
t grep -q 'deprecated.*status-report/scripts/needs-commander.sh' "$tmp/err2"
set +e; bash "$nc_alias" nope <<<'[]' >/dev/null 2>&1; c=$?; set -e
t [ "$c" -eq 2 ]
t grep -q '^exec ' "$nc_alias"
# The alias skill points to /status-report and keeps its own name.
t grep -q '^name: sitrep$' "$here/skills/sitrep/SKILL.md"
t grep -q '/status-report' "$here/skills/sitrep/SKILL.md"

echo "sitrep-alias: $pass passed, $fail failed"; [ "$fail" -eq 0 ]
