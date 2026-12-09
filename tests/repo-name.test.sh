#!/usr/bin/env bash
# Tests for the repo name (SLTY-277): the GitHub repo is saltylvn/the-factory; the old name must not come back.
# Why: a stale name fails closed (settings and trust reads hold, Guarded) or fails a token request, so catch it here, not in an agent run.
# Usage: bash tests/repo-name.test.sh
set -euo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
pass=0; fail=0
t() { if "$@"; then pass=$((pass+1)); else echo "  FAIL: ${FUNCNAME[1]:-}: $*"; fail=$((fail+1)); fi; }

new="saltylvn/the-factory"
old="saltylvn/fac""tory"   # split so this file does not match itself

# The old name followed by anything that ends a repo name (a longer name such as saltylvn/factory-x would be a different repo).
no_old_name() { ! git -C "$here" grep -nIE "${old}([^A-Za-z0-9_-]|\$)" -- . ':!tests/repo-name.test.sh' >&2; }

test_no_old_name_anywhere_tracked() { t no_old_name; }
test_registry_row_uses_new_name() { t grep -Eq "^Factory	${new}	" "$here/ops/projects.tsv"; }
test_settings_default_repo() { t grep -q "FACTORY_REPO:-${new}}" "$here/skills/dispatch/scripts/settings.sh"; }
test_remote_reads_use_new_name() {
  t grep -q "REMOTE_REPO=${new};" "$here/scripts/trust-check.sh"
  t grep -q "REMOTE_REPO=${new};" "$here/skills/dispatch/scripts/settings-main.sh"
}
test_claude_md_names_the_repo() { t grep -q "GitHub: \`${new}\`" "$here/CLAUDE.md"; }

test_no_old_name_anywhere_tracked; test_registry_row_uses_new_name; test_settings_default_repo
test_remote_reads_use_new_name; test_claude_md_names_the_repo
echo "repo-name: $pass passed, $fail failed"; [ "$fail" -eq 0 ]
