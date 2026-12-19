#!/usr/bin/env bash
# Tests for the repo names (SLTY-277; renamed back 2026-12-19): the GitHub repos are saltylvn/factory and saltylvn/the-war-room;
# the old names must not come back.
# Why: a stale name fails closed (settings and trust reads hold, Guarded) or fails a token request, so catch it here, not in an agent run.
# Usage: bash tests/repo-name.test.sh
set -euo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
pass=0; fail=0
t() { if "$@"; then pass=$((pass+1)); else echo "  FAIL: ${FUNCNAME[1]:-}: $*"; fail=$((fail+1)); fi; }

new="saltylvn/factory"
old="saltylvn/the-fac""tory"   # split so this file does not match itself

# The old name followed by anything that ends a repo name (a longer name such as saltylvn/factory-x would be a different repo).
no_old_name() { ! git -C "$here" grep -nIE "${old}([^A-Za-z0-9_-]|\$)" -- . ':!tests/repo-name.test.sh' ':!tests/fixtures/decisions/log.jsonl' >&2; }
# log.jsonl is a hash-chained golden record (decision.sh chain): its old repo names stay, or the chain breaks.

test_no_old_name_anywhere_tracked() { t no_old_name; }
test_registry_row_uses_new_name() { t grep -Eq "^Factory	${new}	" "$here/ops/projects.tsv"; }
test_settings_default_repo() { t grep -q "FACTORY_REPO:-${new}}" "$here/skills/dispatch/scripts/settings.sh"; }
test_remote_reads_use_new_name() {
  t grep -q "REMOTE_REPO=${new};" "$here/scripts/trust-check.sh"
  t grep -q "REMOTE_REPO=${new};" "$here/skills/dispatch/scripts/settings-main.sh"
}
test_claude_md_names_the_repo() { t grep -q "GitHub: \`${new}\`" "$here/CLAUDE.md"; }
# The oversight repo was renamed too (2026-12-09): saltylvn/the-war-room. The local folder stays projects/war-room.
new_wr="saltylvn/the-war-room"; old_wr="saltylvn/war""-room"
no_old_war_room() { ! git -C "$here" grep -nIE "${old_wr}([^A-Za-z0-9_-]|\$)" -- . ':!tests/repo-name.test.sh' >&2; }
test_no_old_war_room_name() { t no_old_war_room; }
test_war_room_registry_row() { t grep -Eq "^War Room	${new_wr}	projects/war-room	" "$here/ops/projects.tsv"; }
test_war_room_settings_default() { t grep -q "WAR_ROOM_REPO:-${new_wr}}" "$here/skills/dispatch/scripts/settings.sh"; }

test_no_old_name_anywhere_tracked; test_registry_row_uses_new_name; test_settings_default_repo
test_remote_reads_use_new_name; test_claude_md_names_the_repo
test_no_old_war_room_name; test_war_room_registry_row; test_war_room_settings_default
echo "repo-name: $pass passed, $fail failed"; [ "$fail" -eq 0 ]
