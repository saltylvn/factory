#!/usr/bin/env bash
# Tests for skills/dispatch/scripts/settings-main.sh with a file argument (phase 6, D12): the Factory settings live in
# ops/factory-settings.md, read the same verified way as ops/dispatch.env: the copy merged on the remote default branch,
# checked against its own blob sha and size, held when the local checkout differs from its HEAD. gh is a stub that
# serves a local file through tests/fixtures/gh-contents.sh and refuses any call it was not told to serve.
# Usage: bash tests/settings-main.test.sh
set -euo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
script="$here/skills/dispatch/scripts/settings-main.sh"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
t() { if "$@"; then pass=$((pass+1)); else echo "  FAIL: ${FUNCNAME[1]:-}: $*"; fail=$((fail+1)); fi; }

mkdir -p "$tmp/bin" "$tmp/remote" "$tmp/root/ops"
export GH_LOG="$tmp/gh.log" GH_CONTENTS="$here/tests/fixtures/gh-contents.sh"
export REMOTE_DISPATCH="$tmp/remote/dispatch.env" REMOTE_SETTINGS="$tmp/remote/factory-settings.md"
cat > "$tmp/bin/gh" <<'EOF'
#!/usr/bin/env bash
echo "$*" >> "$GH_LOG"
base="api --hostname github.com repos/saltylvn/the-factory/contents/"
case "$*" in
  "${base}ops/dispatch.env?ref=refs/heads/main")        REMOTE_PATH=ops/dispatch.env bash "$GH_CONTENTS" "$REMOTE_DISPATCH" ;;
  "${base}ops/factory-settings.md?ref=refs/heads/main") REMOTE_PATH="${STUB_PATH:-ops/factory-settings.md}" bash "$GH_CONTENTS" "$REMOTE_SETTINGS" ;;
  *) echo "unexpected gh call: $*" >&2; exit 1 ;;
esac
EOF
chmod +x "$tmp/bin/gh"; export PATH="$tmp/bin:$PATH"

git_() { git -C "$tmp/root" -c user.name=t -c user.email=t@t -c commit.gpgsign=false "$@"; }
DOC=$'# Factory settings\n\n```json\n{"version":1,"mode":"guarded","repos":{"saltylvn/the-factory":"guarded"},"updatedAt":"2026-12-10T00:00:00Z"}\n```\n'
ENV_TEXT=$'MERGE_GATE_REVIEWER=saltylvn\nIDENTITY_MODE=legacy\n'
# fresh: both files committed locally and served as the remote copy; no gh calls logged yet
fresh() { rm -rf "$tmp/root/.git"; : > "$GH_LOG"; unset REMOTE_MODE STUB_PATH
  printf '%s' "$DOC" > "$tmp/root/ops/factory-settings.md"; printf '%s' "$ENV_TEXT" > "$tmp/root/ops/dispatch.env"
  git_ init -q; git_ add -A; git_ commit -q -m base
  cp "$tmp/root/ops/factory-settings.md" "$REMOTE_SETTINGS"; cp "$tmp/root/ops/dispatch.env" "$REMOTE_DISPATCH"; }
run() { bash "$script" "$@" 2>/dev/null; }

test_default_file_is_dispatch_env() { fresh
  t [ "$(run "$tmp/root" | head -1)" = STATE=ok ]
  t [ "$(run "$tmp/root" | tail -n +2)" = "$(printf '%s' "$ENV_TEXT")" ]
  t grep -qx 'api --hostname github.com repos/saltylvn/the-factory/contents/ops/dispatch.env?ref=refs/heads/main' "$GH_LOG"; }
test_settings_file_ok_and_exact_content() { fresh
  local o; o="$(run "$tmp/root" ops/factory-settings.md; echo x)"
  t [ "$(head -1 <<<"$o")" = STATE=ok ]
  t [ "${o#STATE=ok$'\n'}" = "${DOC}x" ]; }                        # the remote bytes follow, unchanged
test_requests_the_named_file_from_the_main_ref() { fresh; run "$tmp/root" ops/factory-settings.md >/dev/null
  t [ "$(cat "$GH_LOG")" = 'api --hostname github.com repos/saltylvn/the-factory/contents/ops/factory-settings.md?ref=refs/heads/main' ]; }
test_other_files_are_refused_without_a_call() { fresh; local f
  for f in ops/projects.tsv ../ops/factory-settings.md /etc/passwd 'ops/factory-settings.md ' 'ops/*' ops/dispatch.env/../factory-settings.md ''; do
    t [ "$(run "$tmp/root" "$f")" = STATE=unreadable ]; done
  t [ ! -s "$GH_LOG" ]; }
test_extra_arguments_are_refused() { fresh; t [ "$(run "$tmp/root" ops/factory-settings.md ops/dispatch.env)" = STATE=unreadable ]; t [ ! -s "$GH_LOG" ]; }
test_dirty_working_copy_holds_and_prints_no_value() { fresh
  printf '%s' "${DOC//guarded/express}" > "$tmp/root/ops/factory-settings.md"
  t [ "$(run "$tmp/root" ops/factory-settings.md)" = STATE=dirty ]
  t [ ! -s "$GH_LOG" ]; }                                          # the local alarm comes before any remote read
test_untracked_copy_is_dirty() { fresh; git_ rm -q --cached ops/factory-settings.md; git_ commit -q -m untrack
  t [ "$(run "$tmp/root" ops/factory-settings.md)" = STATE=dirty ]; }
test_no_copy_anywhere_is_unreadable() { fresh; git_ rm -q ops/factory-settings.md; git_ commit -q -m gone; rm -f "$REMOTE_SETTINGS"
  t [ "$(run "$tmp/root" ops/factory-settings.md)" = STATE=unreadable ]; }
test_remote_failures_are_unreadable() { fresh; local m
  for m in fail dir badsha badsize badjson nocontent; do t [ "$(REMOTE_MODE=$m run "$tmp/root" ops/factory-settings.md)" = STATE=unreadable ]; done
  rm -f "$REMOTE_SETTINGS"; t [ "$(run "$tmp/root" ops/factory-settings.md)" = STATE=unreadable ]; }   # 404
test_remote_answer_for_another_path_is_unreadable() { fresh
  t [ "$(STUB_PATH=ops/dispatch.env run "$tmp/root" ops/factory-settings.md)" = STATE=unreadable ]; }
test_the_remote_copy_wins_over_a_local_commit() { fresh
  printf '%s' "${DOC//guarded/express}" > "$tmp/root/ops/factory-settings.md"; git_ commit -q -a -m local-express   # HEAD and disk agree: clean
  local o; o="$(run "$tmp/root" ops/factory-settings.md)"
  t [ "$(head -1 <<<"$o")" = STATE=ok ]; t grep -q '"mode":"guarded"' <<<"$o"; t [ "$(grep -c express <<<"$o")" -eq 0 ]; }

# The real file in this repository: valid for settings.sh (no fallback note), and it names every registered repo.
test_real_settings_file_is_valid_and_complete() {
  local f="$here/ops/factory-settings.md" o repo
  t [ -f "$f" ]
  o="$(FACTORY_ROOT="$here" bash "$here/skills/dispatch/scripts/settings.sh" "$f" 2>"$tmp/err")"
  t [ ! -s "$tmp/err" ]                                               # settings.sh falls back with a note when the doc is bad
  t grep -qE '^MODE=(guarded|express)$' <<<"$o"
  while IFS= read -r repo; do [ -n "$repo" ] || continue
    t grep -qE "^REPO $repo (guarded|express|prototype|off)$" <<<"$o"; done < <(awk -F'\t' '!/^#/ && NF >= 2 { print $2 }' "$here/ops/projects.tsv"); }

for f in $(declare -F | awk '/ test_/{print $3}'); do "$f"; done
echo "settings-main: $pass passed, $fail failed"; [ "$fail" -eq 0 ]
