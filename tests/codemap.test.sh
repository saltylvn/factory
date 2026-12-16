#!/usr/bin/env bash
# Tests for scripts/codemap.sh with a fixture repo (GH-180 part a). Usage: bash tests/codemap.test.sh
set -euo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
cm="$here/scripts/codemap.sh"
tmp="$(mktemp -d "${TMPDIR:-/tmp}/codemap.XXXXXX")"; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
t() { if "$@"; then pass=$((pass+1)); else echo "  FAIL: $*"; fail=$((fail+1)); fi; }
no() { ! "$@"; }
r="$tmp/repo"
code_of() { set +e; CODEMAP_ROOT="$r" bash "$cm" "$@" >"$tmp/out" 2>&1; local c=$?; set -e; echo "$c"; }
add() { mkdir -p "$(dirname "$r/$1")"; cat > "$r/$1"; git -C "$r" add "$1"; }

git init -q "$r"
printf '#!/usr/bin/env bash\n# Does the first thing (GH-12). Then more words.\n# Usage: one.sh\n' | add scripts/one.sh
printf '#!/usr/bin/env bash\n# A purpose that runs\n# onto a second line, then stops.\n' | add scripts/two.sh
printf '#!/usr/bin/env bash\necho no purpose\n' | add scripts/three.sh
printf -- '---\nname: build\ndescription: "Builds one ticket. Use when asked."\n---\nbody\n' | add skills/build/SKILL.md
printf '#!/usr/bin/env bash\n# helper\n' | add skills/build/scripts/go.sh
printf -- '---\nname: builder\ndescription: Builder, the builder. Builds one ticket into a PR. Never merges.\nmodel: sonnet\n---\n' | add agents/builder.md
printf '# Agents\n' | add agents/README.md
printf '# Decision record: Use GitHub (OPS-9)\n' | add playbook/decisions/2026-12-10-github.md
printf '# Decisions\n' | add playbook/decisions/README.md
printf '#!/usr/bin/env bash\nt() { :; }\n' | add tests/one.test.sh
printf '# map\ntests/one.test.sh\tscripts/one.sh\ntests/two.test.sh\tscripts/one.sh\n-\tscripts/three.sh\n' | add ops/test-map.tsv

# Print: purpose lines, first sentence only, ticket refs stripped, tests from ops/test-map.tsv.
t [ "$(code_of)" -eq 0 ]
t grep -qx -- '- `one.sh`: Does the first thing; tests: one, two' "$tmp/out"
t grep -qx -- '- `two.sh`: A purpose that runs onto a second line, then stops' "$tmp/out"
t grep -qx -- '- `three.sh`: no purpose line' "$tmp/out"
t grep -qx -- '- `build`: Builds one ticket; scripts: go' "$tmp/out"
t grep -qx -- '- `builder` (sonnet): Builder, the builder. Builds one ticket into a PR' "$tmp/out"
t grep -qx -- '- `2026-12-10-github`: Use GitHub' "$tmp/out"
t no grep -q 'README' "$tmp/out"
# Deterministic: the same repo gives the same bytes.
cp "$tmp/out" "$tmp/first"; code_of >/dev/null; t cmp -s "$tmp/out" "$tmp/first"
# Only tracked files: an untracked script is not listed.
printf '#!/usr/bin/env bash\n# Scratch\n' > "$r/scripts/scratch.sh"
code_of >/dev/null; t no grep -q 'scratch' "$tmp/out"

# check: a missing AGENTS.md fails; write creates it with a header and the markers; then check passes.
t [ "$(code_of check)" -eq 1 ]
t grep -q 'missing' "$tmp/out"
t [ "$(code_of write)" -eq 0 ]
t grep -q '^<!-- codemap:start' "$r/AGENTS.md"
t grep -q '^<!-- codemap:end -->$' "$r/AGENTS.md"
t [ "$(code_of check)" -eq 0 ]
# write keeps hand-written text outside the markers.
{ echo '# Mine'; echo 'Keep me.'; sed -n '/codemap:start/,$p' "$r/AGENTS.md"; echo 'After.'; } > "$tmp/a"; mv "$tmp/a" "$r/AGENTS.md"
t [ "$(code_of write)" -eq 0 ]
t grep -qx 'Keep me.' "$r/AGENTS.md"
t grep -qx 'After.' "$r/AGENTS.md"
t [ "$(code_of check)" -eq 0 ]
# Drift: a new tracked script makes check fail and name the fix.
printf '#!/usr/bin/env bash\n# New one\n' | add scripts/four.sh
t [ "$(code_of check)" -eq 1 ]
t grep -q 'codemap.sh write' "$tmp/out"
t [ "$(code_of write)" -eq 0 ]
t [ "$(code_of check)" -eq 0 ]
# Budget: over CODEMAP_MAX lines, check and write both refuse.
set +e; CODEMAP_ROOT="$r" CODEMAP_MAX=5 bash "$cm" check >"$tmp/out" 2>&1; c=$?; set -e
t [ "$c" -eq 1 ]; t grep -q 'over the budget' "$tmp/out"
set +e; CODEMAP_ROOT="$r" CODEMAP_MAX=5 bash "$cm" write >"$tmp/out" 2>&1; c=$?; set -e
t [ "$c" -eq 2 ]
set +e; CODEMAP_ROOT="$r" CODEMAP_MAX=x bash "$cm" >"$tmp/out" 2>&1; c=$?; set -e
t [ "$c" -eq 2 ]
t [ "$(code_of nonsense)" -eq 2 ]

# The real repo: AGENTS.md is current and the map is within budget, and CLAUDE.md imports it.
set +e; bash "$cm" check >"$tmp/out" 2>&1; c=$?; set -e
t [ "$c" -eq 0 ]
t grep -qx '@AGENTS.md' "$here/CLAUDE.md"

echo "codemap: $pass passed, $fail failed"; [ "$fail" -eq 0 ]
