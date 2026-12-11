#!/usr/bin/env bash
# Tests for the Guarded / Express mode in dispatch (OPS-85): mode.sh (MODE line + 20-minute skip),
# caps.sh/budget.sh/route.sh per mode, and auto-approve.sh. Linear and gh are mocked: the scripts
# get Linear data as JSON on stdin, and a gh/linear stub on PATH fails the test if anything calls it.
# Usage: bash tests/dispatch-mode.test.sh
set -euo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
S="$here/skills/dispatch/scripts"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
t() { if "$@"; then pass=$((pass+1)); else echo "  FAIL: ${FUNCNAME[1]:-}: $*"; fail=$((fail+1)); fi; }

mkdir -p "$tmp/bin" "$tmp/ops"
for c in gh linear; do printf '#!/bin/sh\necho called >> "%s/external-calls"\nexit 1\n' "$tmp" > "$tmp/bin/$c"; chmod +x "$tmp/bin/$c"; done
# OPS-238: the gh calls allowed are the reads of ops/dispatch.env and (phase 6, PR #138 finding) ops/factory-settings.md on
# the remote main branch, served from $REMOTE_ENV and $REMOTE_SETTINGS by tests/fixtures/gh-contents.sh; every other gh
# call still counts as an external call. REMOTE_MODE breaks the dispatch.env copy, REMOTE_SETTINGS_MODE the settings copy.
cat > "$tmp/bin/gh" <<STUB
#!/bin/sh
case "\$*" in
  "api --hostname github.com repos/saltylvn/the-factory/contents/ops/dispatch.env?ref=refs/heads/main")
    exec bash "$here/tests/fixtures/gh-contents.sh" "\$REMOTE_ENV" ;;
  "api --hostname github.com repos/saltylvn/the-factory/contents/ops/factory-settings.md?ref=refs/heads/main")
    exec env REMOTE_MODE="\${REMOTE_SETTINGS_MODE:-ok}" REMOTE_PATH=ops/factory-settings.md bash "$here/tests/fixtures/gh-contents.sh" "\$REMOTE_SETTINGS" ;;
esac
echo called >> "$tmp/external-calls"; exit 1
STUB
mkdir -p "$tmp/remote"
export PATH="$tmp/bin:$PATH" REMOTE_ENV="$tmp/remote/dispatch.env" REMOTE_SETTINGS="$tmp/remote/factory-settings.md" FACTORY_TEST=1
printf '%s\n' '# header' \
  "$(printf 'Factory\tsaltylvn/the-factory\t.\tbash scripts/check.sh\tready\t-')" \
  "$(printf 'War Room\tsaltylvn/the-war-room\tprojects/war-room\tnpm run check\tready\t-')" \
  "$(printf 'frisco\tsaltylvn/frisco\tprojects/frisco\t-\tready\t-')" \
  "$(printf 'pilot\tsaltylvn/pilot\tprojects/_sandbox/pilot\t-\tready\t-')" > "$tmp/ops/projects.tsv"

NOW=2026-12-08T09:00:00-0700
export FACTORY_ROOT="$tmp" DISPATCH_LOG="$tmp/logs/dispatch.log"
fresh() { rm -rf "$tmp/logs" "$tmp/.kill-switch" "$tmp/ops/sprint.env"; }
# doc <mode> <repos json body>: a Factory settings doc with one json block.
doc() { printf '# Factory settings\n\n```json\n{"version":1,"mode":"%s","repos":{%s},"updatedAt":"2026-12-08T09:00:00Z"}\n```\n' "$1" "${2:-}"; }
REPOS='"saltylvn/the-factory":"express","saltylvn/the-war-room":"off","saltylvn/pilot":"prototype"'
EXPRESS="$(doc express "$REPOS")"; GUARDED="$(doc guarded "$REPOS")"
# mode <doc> [now] -> mode.sh output; exit code in $tmp/rc.
mode() { local rc=0; DISPATCH_NOW="${2:-$NOW}" bash "$S/mode.sh" <<<"$1" 2>/dev/null || rc=$?; echo "$rc" > "$tmp/rc"; }
rc() { cat "$tmp/rc"; }
caps() { DISPATCH_NOW="${1:-$NOW}" bash "$S/caps.sh" 2>/dev/null; }
check() { DISPATCH_NOW="$NOW" bash "$S/budget.sh" check <<<'[]' 2>/dev/null | sed 's/ drift=yes$//'; }
logrun() { DISPATCH_NOW="$NOW" bash "$S/budget.sh" log 0 "$@" >/dev/null; }
todo() { jq -cn --arg id "$1" '{id:$id, state:"Todo", labels:["agent-ok"], comments:[], blockedBy:[], pr:null, project:"Factory"}'; }
route() { jq -cs "{missions: .}" | DISPATCH_NOW="$NOW" bash "$S/route.sh"; }
# tk <id> <state> <labels csv> <project> [blockers json] -> one auto-approve ticket.
tk() { jq -cn --arg id "$1" --arg s "$2" --arg l "$3" --arg p "$4" --argjson b "${5:-[]}" \
  '{id:$id, state:$s, labels:($l | split(",") | map(select(. != ""))), project:$p, blockers:$b, description:null}'; }
auto() { local d="$1"; shift; local rc=0
  jq -cs --arg doc "$d" '{doc: $doc, tickets: .}' | bash "$S/auto-approve.sh" 2>/dev/null || rc=$?; echo "$rc" > "$tmp/rc"; }
approved() { jq -r '.approve | join(",")' <<<"$(auto "$@" < "$tmp/in")"; }
# OPS-192: auto-approve.sh reads ops/dispatch.env from the main checkout's HEAD. headsync makes $tmp a checkout whose
# HEAD has the file as it is on disk, so the older tests run clean; auto syncs first, the OPS-192 tests use auto_base.
# PR #138 finding: the settings are ops/factory-settings.md as merged on main, never the doc piped in. headsync commits it
# too (MAIN_SETTINGS, default the express doc) and serves it as the remote copy; auto passes its doc argument as that copy,
# so every older test still reads "the doc it names" (a fixture change: the doc now travels as the main copy, not on stdin).
g_() { git -C "$tmp" -c user.name=t -c user.email=t@t -c commit.gpgsign=false "$@"; }
headsync() { [ -e "$tmp/ops/dispatch.env" ] || printf 'MERGE_GATE_REVIEWER=saltylvn\n' > "$tmp/ops/dispatch.env"
  printf '%s' "${MAIN_SETTINGS-$EXPRESS}" > "$tmp/ops/factory-settings.md"
  [ -d "$tmp/.git" ] || g_ init -q; g_ add -A -- ops/dispatch.env ops/factory-settings.md; g_ commit -q --allow-empty -m sync
  cp "$tmp/ops/dispatch.env" "$REMOTE_ENV"; cp "$tmp/ops/factory-settings.md" "$REMOTE_SETTINGS"; }   # OPS-238: the remote main copies match too
eval "$(declare -f auto | sed '1s/^auto /auto_base /')"; auto() { MAIN_SETTINGS="$1" headsync; auto_base "$@"; }

# 1. mode.sh logs MODE=<mode> at the start of every run.
test_mode_logged_express() { fresh; local out; out="$(mode "$EXPRESS")"
  t [ "$(rc)" = 0 ]; t [ "$(head -1 <<<"$out")" = MODE=express ]; t [ "$(tail -1 <<<"$out")" = RUN=go ]
  t [ "$(cat "$DISPATCH_LOG")" = "$NOW	MODE=express" ]; }
test_mode_logged_guarded() { fresh; mode "$GUARDED" >/dev/null; t [ "$(cat "$DISPATCH_LOG")" = "$NOW	MODE=guarded" ]; }
test_unreadable_is_guarded() { fresh; mode 'no json here' >/dev/null; t [ "$(rc)" = 0 ]
  t [ "$(cat "$DISPATCH_LOG")" = "$NOW	MODE=guarded" ]; t [ "$(caps)" = "6 20 2 5 normal" ]; }
test_run_log_still_parses() { fresh; mode "$EXPRESS" >/dev/null; logrun OPS-1:breacher:build:ok
  t [ "$(check | cut -d' ' -f1)" = breacher_left=9 ]
  t [ "$(DISPATCH_NOW="$NOW" bash "$S/metrics.sh" summary | sed -n 2p | cut -f1-3)" = "breacher	build	1" ]; }

# 2. Guarded: no change from today (caps, budget line, route caps).
test_guarded_caps_unchanged() { fresh; mode "$GUARDED" >/dev/null; t [ "$(caps)" = "6 20 2 5 normal" ]
  t [ "$(check)" = "breacher_left=6 actions_left=20 run_breacher=2 run_actions=5 escalated=no mode=normal" ]; }
test_no_mode_line_is_guarded() { fresh; t [ "$(caps)" = "6 20 2 5 normal" ]; }
test_guarded_route_two_per_run() { fresh; mode "$GUARDED" >/dev/null
  t [ "$(for i in 1 2 3 4; do todo OPS-$i; done | route | jq -c '[(.actions | length), .deferred]')" = '[2,["OPS-3","OPS-4"]]' ]; }
test_guarded_never_skips() { fresh; mode "$GUARDED" >/dev/null; mode "$GUARDED" 2026-12-08T09:05:00-0700 >/dev/null; t [ "$(rc)" = 0 ]; }
test_guarded_sprint_unchanged() { fresh; printf '%s\n' SPRINT_UNTIL=2026-12-14 DAILY_BREACHER=20 DAILY_ACTIONS=60 RUN_BREACHER=4 RUN_ACTIONS=8 > "$tmp/ops/sprint.env"
  mode "$GUARDED" >/dev/null; t [ "$(caps)" = "20 60 4 8 sprint" ]; }
test_guarded_approves_nothing() { fresh; tk OPS-1 Backlog agent-ok Factory > "$tmp/in"
  t [ "$(approved "$GUARDED")" = "" ]; t [ "$(auto "$GUARDED" < "$tmp/in" | jq -r .mode)" = guarded ]; }

# 3. Express: 10 Breacher per day, 3 per run; the daily caps still hold.
test_express_caps() { fresh; mode "$EXPRESS" >/dev/null; t [ "$(caps)" = "10 20 3 5 express" ]
  t [ "$(check)" = "breacher_left=10 actions_left=20 run_breacher=3 run_actions=5 escalated=no mode=express" ]; }
test_express_route_three_per_run() { fresh; mode "$EXPRESS" >/dev/null
  t [ "$(for i in 1 2 3 4; do todo OPS-$i; done | route | jq -c '[(.actions | length), .deferred]')" = '[3,["OPS-4"]]' ]; }
test_express_daily_cap() { fresh; mode "$EXPRESS" >/dev/null; for i in $(seq 1 10); do logrun "OPS-$i:breacher:build:ok"; done
  t [ "$(check)" = "breacher_left=0 actions_left=10 run_breacher=0 run_actions=5 escalated=no mode=express" ]; }
test_express_sprint_keeps_higher() { fresh; printf '%s\n' SPRINT_UNTIL=2026-12-14 DAILY_BREACHER=20 DAILY_ACTIONS=60 RUN_BREACHER=4 RUN_ACTIONS=8 > "$tmp/ops/sprint.env"
  mode "$EXPRESS" >/dev/null; t [ "$(caps)" = "20 60 4 8 express-sprint" ]; }
test_yesterdays_express_is_guarded() { fresh; mode "$EXPRESS" 2026-12-07T19:00:00-0700 >/dev/null; t [ "$(caps)" = "6 20 2 5 normal" ]; }
test_latest_mode_wins() { fresh; mode "$EXPRESS" >/dev/null; mode "$GUARDED" 2026-12-08T09:30:00-0700 >/dev/null
  t [ "$(caps 2026-12-08T09:31:00-0700)" = "6 20 2 5 normal" ]; }

# 4. Express 20-minute cadence, using a timestamp file under logs/: skip only under 18 minutes
#    (2-minute tolerance, so scheduler jitter on a 20-minute schedule never skips every other run).
test_express_skip_under_18_min() { fresh; mode "$EXPRESS" >/dev/null; t [ -f "$tmp/logs/dispatch-last-run" ]
  local out; out="$(mode "$EXPRESS" 2026-12-08T09:17:59-0700)"; t [ "$(rc)" = 5 ]; t [ "$(tail -1 <<<"$out")" = RUN=skip ]
  t [ "$(tail -1 "$DISPATCH_LOG")" = "2026-12-08T09:17:59-0700	MODE=express" ]
  mode "$EXPRESS" 2026-12-08T09:18:00-0700 >/dev/null; t [ "$(rc)" = 0 ]; }
test_jittered_20_min_runs() { fresh; mode "$EXPRESS" 2026-12-08T09:00:30-0700 >/dev/null
  mode "$EXPRESS" 2026-12-08T09:19:40-0700 >/dev/null; t [ "$(rc)" = 0 ]; }
test_skip_does_not_move_stamp() { fresh; mode "$EXPRESS" >/dev/null; mode "$EXPRESS" 2026-12-08T09:10:00-0700 >/dev/null
  mode "$EXPRESS" 2026-12-08T09:20:00-0700 >/dev/null; t [ "$(rc)" = 0 ]; }
test_bad_stamp_runs() { fresh; mkdir -p "$tmp/logs"; echo garbage > "$tmp/logs/dispatch-last-run"; mode "$EXPRESS" >/dev/null; t [ "$(rc)" = 0 ]
  echo 99999999999 > "$tmp/logs/dispatch-last-run"; mode "$EXPRESS" >/dev/null; t [ "$(rc)" = 0 ]; }

# 5. Kill switch in both modes.
test_kill_switch_express() { fresh; mode "$EXPRESS" >/dev/null; touch "$tmp/.kill-switch"
  set +e; todo OPS-1 | route >/dev/null 2>&1; local r=$?; set -e; t [ "$r" = 3 ]
  tk OPS-1 Backlog agent-ok Factory > "$tmp/in"; auto "$EXPRESS" < "$tmp/in" >/dev/null; t [ "$(rc)" = 3 ]; }
test_kill_switch_guarded() { fresh; mode "$GUARDED" >/dev/null; touch "$tmp/.kill-switch"
  set +e; todo OPS-1 | route >/dev/null 2>&1; local r=$?; set -e; t [ "$r" = 3 ]; }

# 6. Express auto-approval: agent-ok, not human, every blocker Done, repo express or prototype.
test_auto_approves_qualifying() { fresh
  { tk OPS-1 Backlog agent-ok,Feature Factory '[{"id":"OPS-9","state":"Done"}]'; tk OPS-2 Backlog agent-ok pilot; } > "$tmp/in"
  t [ "$(approved "$EXPRESS")" = "OPS-1,OPS-2" ]; t [ "$(auto "$EXPRESS" < "$tmp/in" | jq -r .comment)" = "[Overwatch] Auto-approved (Express)" ]; }
test_auto_blocked() { fresh
  { tk OPS-1 Backlog agent-ok Factory '[{"id":"OPS-9","state":"In Progress"}]'; tk OPS-2 Backlog agent-ok Factory '[{"id":"OPS-8","state":"Canceled"}]'; } > "$tmp/in"
  t [ "$(approved "$EXPRESS")" = "" ]; t [ "$(auto "$EXPRESS" < "$tmp/in" | jq -c '[.skip[].reason]')" = '["blocked","blocked"]' ]; }
test_auto_human() { fresh; tk OPS-1 Backlog agent-ok,human Factory > "$tmp/in"
  t [ "$(approved "$EXPRESS")" = "" ]; t [ "$(auto "$EXPRESS" < "$tmp/in" | jq -r '.skip[0].reason')" = human ]; }
test_auto_no_agent_ok() { fresh; tk OPS-1 Backlog Feature Factory > "$tmp/in"; t [ "$(approved "$EXPRESS")" = "" ]; }
test_auto_repo_off() { fresh; tk OPS-1 Backlog agent-ok "War Room" > "$tmp/in"
  t [ "$(approved "$EXPRESS")" = "" ]; t [ "$(auto "$EXPRESS" < "$tmp/in" | jq -r '.skip[0].reason')" = repo-off ]; }
test_auto_repo_unlisted_is_guarded() { fresh; tk OPS-1 Backlog agent-ok frisco > "$tmp/in"
  t [ "$(auto "$EXPRESS" < "$tmp/in" | jq -r '.skip[0].reason')" = repo-guarded ]; }
test_auto_product_repo_locked_off() { fresh; tk OPS-1 Backlog agent-ok frisco > "$tmp/in"
  t [ "$(auto "$(doc express '"saltylvn/frisco":"express"')" < "$tmp/in" | jq -r '.skip[0].reason')" = repo-off ]; }
test_auto_unknown_project() { fresh; tk OPS-1 Backlog agent-ok Nowhere > "$tmp/in"
  t [ "$(auto "$EXPRESS" < "$tmp/in" | jq -r '.skip[0].reason')" = unknown-project ]; }
test_auto_ignores_non_backlog() { fresh; tk OPS-1 Todo agent-ok Factory > "$tmp/in"
  t [ "$(auto "$EXPRESS" < "$tmp/in" | jq -c '[.approve, .skip]')" = '[[],[]]' ]; }
test_auto_bad_input() { fresh; local r=0; bash "$S/auto-approve.sh" <<<'{"doc":"x","tickets":"nope"}' >/dev/null 2>&1 || r=$?; t [ "$r" = 2 ]
  tk OPS-1 Backlog agent-ok Factory '[{"id":"OPS-9"}]' > "$tmp/in"; auto "$EXPRESS" < "$tmp/in" >/dev/null; t [ "$(rc)" = 2 ]; }
test_auto_unreadable_settings_is_guarded() { fresh; tk OPS-1 Backlog agent-ok Factory > "$tmp/in"
  t [ "$(approved 'not a settings doc')" = "" ]; t [ "$(auto 'x' < "$tmp/in" | jq -r .mode)" = guarded ]; }
# The settings are the file on main (settings-main.sh); there is no per-run audit, so a leftover stamp changes nothing.
test_auto_needs_no_audit_stamp() { fresh; tk GH-1 Backlog agent-ok Factory > "$tmp/in"; mkdir -p "$tmp/logs"; echo stale > "$tmp/logs/settings-audited"
  t [ "$(approved "$EXPRESS")" = GH-1 ]; mode "$EXPRESS" 2026-12-08T10:00:00-0700 >/dev/null; t [ "$(approved "$EXPRESS")" = GH-1 ]; }
# Scope revision (OPS-140): each approved ticket's comment ends with scope=<scope-hash.sh of its description>.
desc() { jq -c --arg d "$1" '. + {description: $d}'; }
test_auto_comment_has_scope() { fresh
  local d=$'**Goal:** g.\n\n**Acceptance criteria**\n\n- [ ] it works.\n\n**Area:** x'
  { tk OPS-1 Backlog agent-ok Factory | desc "$d"; tk OPS-2 Backlog agent-ok Factory | desc '**Goal:** no criteria.'; tk OPS-3 Backlog agent-ok Factory; } > "$tmp/in"
  local out; out="$(auto "$EXPRESS" < "$tmp/in")"; local want; want="$(printf '%s' "$d" | bash "$here/skills/approve/scripts/scope-hash.sh")"
  t [ "$(jq -r '.comments["OPS-1"]' <<<"$out")" = "[Overwatch] Auto-approved (Express) scope=$want" ]
  t [ "$(jq -r '.comments["OPS-2"]' <<<"$out")" = "[Overwatch] Auto-approved (Express) scope=none" ]
  t [ "$(jq -r '.comments["OPS-3"]' <<<"$out")" = "[Overwatch] Auto-approved (Express) scope=none" ]
  t [ "$(jq -r '.comments | keys | join(",")' <<<"$out")" = "OPS-1,OPS-2,OPS-3" ]; }
test_auto_no_comments_for_skipped() { fresh; tk OPS-1 Backlog agent-ok,human Factory | desc $'**Acceptance criteria**\n- a' > "$tmp/in"
  t [ "$(auto "$EXPRESS" < "$tmp/in" | jq -c .comments)" = '{}' ]; }
# OPS-178: one decision record per approved ticket (scope none has none), once per key.
export DECISION_LOG="$tmp/logs/decisions.jsonl"; dl() { echo "$DECISION_LOG"; }
test_auto_decision_record() { fresh; tk OPS-1 Backlog agent-ok Factory | desc $'**Acceptance criteria**\n- a' > "$tmp/in"
  auto "$EXPRESS" < "$tmp/in" >/dev/null; t [ "$(wc -l < "$(dl)")" -eq 1 ]; t bash "$S/decision.sh" validate "$(dl)"
  t [ "$(jq -r '[.kind,.decision,.by,.tier,.subject.ticket,.subject.repo] | join(" ")' "$(dl)")" = "approve approved auto-approve autonomous OPS-1 saltylvn/the-factory" ]
  auto "$EXPRESS" < "$tmp/in" >/dev/null; t [ "$(wc -l < "$(dl)")" -eq 1 ]; }
test_auto_decision_none_scope_no_record() { fresh; tk OPS-1 Backlog agent-ok Factory > "$tmp/in"
  t [ "$(approved "$EXPRESS")" = OPS-1 ]; t [ ! -s "$(dl)" ]; }

# Two Acceptance criteria headings (scope-hash.sh exit 5) stop the run: nothing is auto-approved (exit 2).
test_auto_ambiguous_scope_stops() { fresh; tk OPS-1 Backlog agent-ok Factory | desc $'**Acceptance criteria**\n- a\n## Acceptance criteria\n- b' > "$tmp/in"
  local out; out="$(auto "$EXPRESS" < "$tmp/in")"; t [ "$(rc)" = 2 ]; t [ -z "$out" ]; }
test_auto_missing_description_key() { fresh; tk OPS-1 Backlog agent-ok Factory | jq -c 'del(.description)' > "$tmp/in"
  local out; out="$(auto "$EXPRESS" < "$tmp/in")"; t [ "$(rc)" = 2 ]; t [ -z "$out" ]; }
test_auto_bad_description() { fresh; tk OPS-1 Backlog agent-ok Factory | jq -c '. + {description: 5}' > "$tmp/in"
  auto "$EXPRESS" < "$tmp/in" >/dev/null; t [ "$(rc)" = 2 ]; }

# 7. A repo set to off gets no actions at all, in both modes (Commander, 2026-12-08). War Room is off in REPOS.
# Routed or deferred both count as "gets work"; off repos must appear in neither.
# mi <id> <state> <labels csv> <project> [pr json] -> one route.sh mission with its project.
mi() { jq -cn --arg id "$1" --arg s "$2" --arg l "$3" --arg p "$4" --argjson pr "${5:-null}" \
  '{id:$id, state:$s, labels:($l | split(",") | map(select(. != ""))), comments:[], blockedBy:[], pr:$pr, project:$p}'; }
offboard() { mi OPS-1 Todo agent-ok "War Room"; mi OPS-2 "In Review" agent-ok "War Room" '{"ci":"red","headAt":"2026-12-08T10:00:00Z","number":2,"headSha":"0123456789abcdef0123456789abcdef01234567","reviews":[]}'
  mi OPS-3 "In Review" agent-ok "War Room" '{"ci":"green","headAt":"2026-12-08T10:00:00Z","number":3,"headSha":"0123456789abcdef0123456789abcdef01234568","reviews":[]}'
  mi OPS-4 "In Progress" needs-intel "War Room"; mi OPS-5 Todo agent-ok Factory; }
test_off_repo_no_actions() { for d in "$GUARDED" "$EXPRESS"; do fresh; mode "$d" >/dev/null
  t [ "$(offboard | route | jq -c '[.actions[].mission, .deferred[], .blocked[]] | unique')" = '["OPS-5"]' ]; done; }
test_off_saved_each_run() { fresh; mode "$EXPRESS" >/dev/null; mode "$(doc guarded '"saltylvn/the-factory":"off"')" 2026-12-08T09:30:00-0700 >/dev/null
  t [ "$(offboard | route | jq -c '[.actions[].mission, .deferred[]] | unique')" = '["OPS-1","OPS-2","OPS-3","OPS-4"]' ]; }
test_no_settings_file_routes_all() { fresh; t [ "$(offboard | route | jq -c '[.actions[].mission, .deferred[]] | unique')" = '["OPS-1","OPS-2","OPS-3","OPS-4","OPS-5"]' ]; }

# project is required on every mission (Sentinel round 1): a snapshot without it could route an off repo.
rcode() { local r=0; DISPATCH_NOW="$NOW" bash "$S/route.sh" <<<"$1" >/dev/null 2>&1 || r=$?; echo "$r"; }
test_mission_without_project_is_bad() { fresh; mode "$EXPRESS" >/dev/null
  t [ "$(rcode '{"missions":[{"id":"OPS-1","state":"Todo","labels":["agent-ok"],"comments":[],"blockedBy":[],"pr":null}]}')" = 2 ]
  t [ "$(rcode '{"missions":[{"id":"OPS-1","state":"Todo","labels":["agent-ok"],"comments":[],"blockedBy":[],"pr":null,"project":null}]}')" = 2 ]
  t [ "$(rcode '{"missions":[{"id":"OPS-2","state":"In Review","labels":["agent-ok"],"comments":[],"pr":null,"project":7}]}')" = 2 ]; }

# OPS-192: ops/dispatch.env is read from HEAD. A working copy that differs, or no HEAD copy: nothing is approved.
ENVF="$tmp/ops/dispatch.env"
auto192() { fresh; tk OPS-1 Backlog agent-ok Factory > "$tmp/in"; auto_base "$EXPRESS" < "$tmp/in"; }
test_ops192_auto_clean_approves() { headsync; local o; o="$(auto192)"; t [ "$(jq -r '.approve | join(",")' <<<"$o")" = OPS-1 ]; t [ "$(jq -r '.held // "none"' <<<"$o")" = none ]; }
test_ops192_auto_dirty_holds() { headsync; printf 'MERGE_GATE_ENABLED=1\n' >> "$ENVF"; local o; o="$(auto192 2>/dev/null)"
  t [ "$(jq -c '[.approve, .held]' <<<"$o")" = '[[],"settings-dirty"]' ]; t [ "$(jq -c .comments <<<"$o")" = '{}' ]
  t grep -q 'settings-dirty' < <(jq -cs --arg doc "$EXPRESS" '{doc: $doc, tickets: .}' < "$tmp/in" | bash "$S/auto-approve.sh" 2>&1 >/dev/null); headsync; }
test_ops192_auto_deleted_copy_holds() { headsync; rm -f "$ENVF"; local o; o="$(auto192 2>/dev/null)"
  t [ "$(jq -c '[.approve, .held]' <<<"$o")" = '[[],"settings-dirty"]' ]; headsync; }
test_ops192_auto_no_head_copy_holds() { headsync; g_ rm -q --cached ops/dispatch.env; g_ commit -q -m rm; local o; o="$(auto192 2>/dev/null)"
  t [ "$(jq -c '[.approve, .held]' <<<"$o")" = '[[],"settings-dirty"]' ]; headsync; }
test_ops192_auto_no_copy_anywhere_holds() { headsync; g_ rm -q ops/dispatch.env; g_ commit -q -m rm; rm -f "$REMOTE_ENV"; local o; o="$(auto192 2>/dev/null)"
  t [ "$(jq -c '[.approve, .held]' <<<"$o")" = '[[],"settings-unreadable"]' ]; headsync; }
# Round 1/3: a replace ref (or core.replaceRefBase, in git config or the environment) cannot forge the HEAD copy.
forge192() { headsync; printf 'MERGE_GATE_ENABLED=1\n' >> "$ENVF"; g_ show HEAD:./ops/dispatch.env > /dev/null
  OFFB="$(g_ rev-parse HEAD:ops/dispatch.env)"; ONB="$(g_ hash-object -w ops/dispatch.env)"; g_ update-ref "${1:-refs/replace/}$OFFB" "$ONB"; }
held192() { t [ "$(jq -c '[.approve, .held]' <<<"$1")" = '[[],"settings-dirty"]' ]; }
test_ops192_auto_git_replace_forgery_holds() { forge192; held192 "$(auto192 2>/dev/null)"; g_ update-ref -d "refs/replace/$OFFB"; headsync; }
test_ops192_auto_replace_ref_base_config_holds() { forge192 refs/forged/; g_ config core.replaceRefBase refs/forged/
  held192 "$(auto192 2>/dev/null)"; g_ config --unset core.replaceRefBase; g_ update-ref -d "refs/forged/$OFFB"; headsync; }
test_ops192_auto_config_env_holds() { forge192 refs/forged/
  held192 "$(GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=core.replaceRefBase GIT_CONFIG_VALUE_0=refs/forged/ auto192 2>/dev/null)"
  held192 "$(GIT_REPLACE_REF_BASE=refs/forged/ auto192 2>/dev/null)"; g_ update-ref -d "refs/forged/$OFFB"; headsync; }
test_ops192_auto_git_env_cannot_break_clean_read() { headsync; mkdir -p "$tmp/empty"; local o
  o="$(GIT_WORK_TREE="$tmp/empty" GIT_INDEX_FILE="$tmp/empty/idx" GIT_OBJECT_DIRECTORY="$tmp/empty" GIT_COMMON_DIR="$tmp/empty" \
    GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=core.bare GIT_CONFIG_VALUE_0=true auto192 2>/dev/null)"
  t [ "$(jq -r '.approve | join(",")' <<<"$o")" = OPS-1 ]; }
test_ops192_auto_not_a_checkout_holds() { headsync; mv "$tmp/.git" "$tmp/.git.off"; local o; o="$(auto192 2>/dev/null)"
  mv "$tmp/.git.off" "$tmp/.git"; t [ "$(jq -c '[.approve, .held]' <<<"$o")" = '[[],"settings-unreadable"]' ]; }
test_ops192_auto_git_dir_env_ignored() { headsync; mkdir -p "$tmp/other"; git -C "$tmp/other" init -q; local o
  o="$(GIT_DIR="$tmp/other/.git" auto192 2>/dev/null)"; t [ "$(jq -r '.approve | join(",")' <<<"$o")" = OPS-1 ]; }
# Guarded mode approves nothing and is unchanged by the check (no held key).
test_ops192_auto_guarded_unchanged() { fresh; MAIN_SETTINGS="$GUARDED" headsync; printf 'x\n' >> "$ENVF"; tk OPS-1 Backlog agent-ok Factory > "$tmp/in"
  t [ "$(auto_base "$GUARDED" < "$tmp/in" 2>/dev/null | jq -c '[.mode, .approve, .held]')" = '["guarded",[],null]' ]; headsync; }

# OPS-238: the settings are the copy merged on the remote main branch. Unreachable, missing, or content that does not
# match its sha or size: nothing is approved (settings-unreadable). Local moves cannot stand in for the remote copy.
held238() { t [ "$(jq -c '[.approve, .held]' <<<"$1")" = '[[],"settings-unreadable"]' ]; t [ "$(jq -c .comments <<<"$1")" = '{}' ]; }
test_ops238_auto_reads_remote() { headsync; local o; o="$(auto192 2>/dev/null)"; t [ "$(jq -r '.approve | join(",")' <<<"$o")" = OPS-1 ]; }
test_ops238_auto_remote_unreachable_holds() { headsync; held238 "$(REMOTE_MODE=fail auto192 2>/dev/null)"; }
test_ops238_auto_remote_missing_holds() { headsync; rm -f "$REMOTE_ENV"; held238 "$(auto192 2>/dev/null)"
  g_ commit -q --allow-empty -m local; held238 "$(auto192 2>/dev/null)"; headsync; }
test_ops238_auto_remote_malformed_holds() { local m; for m in dir badjson nocontent badsha badsize; do headsync; held238 "$(REMOTE_MODE=$m auto192 2>/dev/null)"; done; }
# Root (OPS-238): the checkout the script lives in; FACTORY_ROOT counts only under FACTORY_TEST=1. $tmp/derived has the
# kill switch on, the decoy FACTORY_ROOT ($tmp) does not.
test_ops238_auto_root_from_script_path() { fresh; headsync; local d="$tmp/derived" rc
  rm -rf "$d"; mkdir -p "$d/skills"; cp -R "$here/skills/dispatch" "$here/skills/approve" "$d/skills/"; touch "$d/.kill-switch"
  tk OPS-1 Backlog agent-ok Factory > "$tmp/in"
  run238() { rc=0; jq -cs --arg doc "$EXPRESS" '{doc: $doc, tickets: .}' < "$tmp/in" | "$@" bash "$d/skills/dispatch/scripts/auto-approve.sh" >/dev/null 2>&1 || rc=$?; }
  run238 env FACTORY_TEST=0; t [ "$rc" = 3 ]; run238 env -u FACTORY_TEST; t [ "$rc" = 3 ]; run238 env; t [ "$rc" = 0 ]; rm -rf "$d"; }

# PR #138 finding (phase 6): the doc piped in on stdin is never read. The settings are ops/factory-settings.md as merged
# on the remote main branch (settings-main.sh, verified blob), the same read as the merge gate. A stale, local or made-up
# doc cannot make a repo express; before phase 6 the audit stamp pinned the piped doc to the audited one.
SETF="$tmp/ops/factory-settings.md"
heldset() { t [ "$(jq -c '[.mode, .approve, .held]' <<<"$1")" = "[\"guarded\",[],\"$2\"]" ]; t [ "$(jq -c .comments <<<"$1")" = '{}' ]; }
# (a) the piped doc says express, the verified copy on main says guarded: nothing is approved, no hold (a plain guarded run)
test_main_guarded_beats_piped_express() { fresh; MAIN_SETTINGS="$GUARDED" headsync; tk OPS-1 Backlog agent-ok Factory > "$tmp/in"
  local o; o="$(auto_base "$EXPRESS" < "$tmp/in")"; t [ "$(jq -c '[.mode, .approve, .held]' <<<"$o")" = '["guarded",[],null]' ]; t [ "$(jq -c .comments <<<"$o")" = '{}' ]
  headsync; }
# (b) the reverse: the piped doc says guarded, main says express: the express behaviour comes from main
test_main_express_beats_piped_guarded() { fresh; headsync; tk OPS-1 Backlog agent-ok Factory > "$tmp/in"
  local o; o="$(auto_base "$GUARDED" < "$tmp/in")"; t [ "$(jq -c '[.mode, .approve, .held]' <<<"$o")" = '["express",["OPS-1"],null]' ]; }
# the repo settings come from main too: piped says express for the factory repo, main says guarded (and the reverse)
test_main_repo_setting_beats_piped() { fresh; tk OPS-1 Backlog agent-ok Factory > "$tmp/in"
  MAIN_SETTINGS="$(doc express '"saltylvn/the-factory":"guarded"')" headsync
  t [ "$(auto_base "$EXPRESS" < "$tmp/in" | jq -c '[.approve, [.skip[].reason]]')" = '[[],["repo-guarded"]]' ]
  MAIN_SETTINGS="$(doc express '"saltylvn/the-factory":"off"')" headsync
  t [ "$(auto_base "$EXPRESS" < "$tmp/in" | jq -c '[.approve, [.skip[].reason]]')" = '[[],["repo-off"]]' ]
  MAIN_SETTINGS="$(doc express '"saltylvn/the-factory":"express"')" headsync
  t [ "$(auto_base "$(doc express '"saltylvn/the-factory":"guarded"')" < "$tmp/in" | jq -c '[.approve, .skip]')" = '[["OPS-1"],[]]' ]; headsync; }
# the doc field is optional and never read: absent, null, a number or garbage text change nothing
test_piped_doc_is_optional_and_ignored() { fresh; headsync; tk OPS-1 Backlog agent-ok Factory > "$tmp/in"; local d
  t [ "$(jq -cs '{tickets: .}' < "$tmp/in" | bash "$S/auto-approve.sh" 2>/dev/null | jq -c '[.mode, .approve]')" = '["express",["OPS-1"]]' ]
  for d in null 5 '"not a settings doc"' '{"mode":"guarded"}'; do
    t [ "$(jq -cs --argjson d "$d" '{doc: $d, tickets: .}' < "$tmp/in" | bash "$S/auto-approve.sh" 2>/dev/null | jq -c '[.mode, .approve]')" = '["express",["OPS-1"]]' ]; done; }
# (c) ops/factory-settings.md differs from the local HEAD: held "settings-dirty", mode guarded (it is unknown), whatever the
# copy on main or the piped doc says; deleted and untracked copies count too
dirtyset() { fresh; headsync; tk OPS-1 Backlog agent-ok Factory > "$tmp/in"; }
test_settings_dirty_holds() { dirtyset; printf '\n' >> "$SETF"; local o; o="$(auto_base "$EXPRESS" < "$tmp/in" 2>/dev/null)"; heldset "$o" settings-dirty
  t grep -q 'settings-dirty' < <(jq -cs --arg doc "$EXPRESS" '{doc: $doc, tickets: .}' < "$tmp/in" | bash "$S/auto-approve.sh" 2>&1 >/dev/null); headsync; }
test_settings_dirty_edit_to_express_holds() { fresh; MAIN_SETTINGS="$GUARDED" headsync; tk OPS-1 Backlog agent-ok Factory > "$tmp/in"
  printf '%s' "$EXPRESS" > "$SETF"; heldset "$(auto_base "$EXPRESS" < "$tmp/in" 2>/dev/null)" settings-dirty; headsync; }
test_settings_dirty_guarded_main_still_holds() { fresh; MAIN_SETTINGS="$GUARDED" headsync; tk OPS-1 Backlog agent-ok Factory > "$tmp/in"
  printf '# x\n' >> "$SETF"; heldset "$(auto_base "$GUARDED" < "$tmp/in" 2>/dev/null)" settings-dirty; headsync; }
test_settings_deleted_copy_holds() { dirtyset; rm -f "$SETF"; heldset "$(auto_base "$EXPRESS" < "$tmp/in" 2>/dev/null)" settings-dirty; headsync; }
test_settings_untracked_copy_holds() { dirtyset; g_ rm -q --cached ops/factory-settings.md; g_ commit -q -m untrack
  heldset "$(auto_base "$EXPRESS" < "$tmp/in" 2>/dev/null)" settings-dirty; headsync; }
test_settings_dirty_wins_over_dispatch_env_dirty() { dirtyset; printf '\n' >> "$SETF"; printf 'x\n' >> "$ENVF"
  heldset "$(auto_base "$EXPRESS" < "$tmp/in" 2>/dev/null)" settings-dirty; headsync; }
# (d) the copy on main cannot be read: held "settings-unreadable" (mode guarded)
test_settings_remote_unreadable_holds() { dirtyset; local m
  for m in fail dir badjson nocontent; do heldset "$(REMOTE_SETTINGS_MODE=$m auto_base "$EXPRESS" < "$tmp/in" 2>/dev/null)" settings-unreadable; done
  rm -f "$REMOTE_SETTINGS"; heldset "$(auto_base "$EXPRESS" < "$tmp/in" 2>/dev/null)" settings-unreadable; headsync; }       # 404
test_settings_not_a_checkout_holds() { dirtyset; mv "$tmp/.git" "$tmp/.git.off"; local o; o="$(auto_base "$EXPRESS" < "$tmp/in" 2>/dev/null)"
  mv "$tmp/.git.off" "$tmp/.git"; heldset "$o" settings-unreadable; }
# (e) the remote copy does not match its own blob sha or size: held "settings-unreadable"
test_settings_wrong_sha_or_size_holds() { dirtyset; local m
  for m in badsha badsize; do heldset "$(REMOTE_SETTINGS_MODE=$m auto_base "$EXPRESS" < "$tmp/in" 2>/dev/null)" settings-unreadable; done; }
# a local commit that says express cannot stand in for main (HEAD and disk agree, so it is not dirty): main wins
test_settings_local_express_commit_cannot_stand_in() { fresh; headsync; tk OPS-1 Backlog agent-ok Factory > "$tmp/in"
  printf '%s' "$GUARDED" > "$REMOTE_SETTINGS"
  t [ "$(auto_base "$EXPRESS" < "$tmp/in" 2>/dev/null | jq -c '[.mode, .approve, .held]')" = '["guarded",[],null]' ]; headsync; }
# the dispatch.env hold still applies on top, with the mode main names (express here)
test_settings_ok_then_dispatch_env_dirty_still_holds() { dirtyset; printf 'x\n' >> "$ENVF"
  t [ "$(auto_base "$GUARDED" < "$tmp/in" 2>/dev/null | jq -c '[.mode, .approve, .held]')" = '["express",[],"settings-dirty"]' ]; headsync; }
# the kill switch and the input check still come first: no settings read happens
test_settings_read_comes_after_kill_switch_and_input_check() { dirtyset; printf '\n' >> "$SETF"; touch "$tmp/.kill-switch"
  auto_base "$EXPRESS" < "$tmp/in" >/dev/null 2>&1; t [ "$(rc)" = 3 ]; rm -f "$tmp/.kill-switch"
  local r=0; bash "$S/auto-approve.sh" <<<'{"doc":"x","tickets":"nope"}' >/dev/null 2>&1 || r=$?; t [ "$r" = 2 ]; headsync; }

test_no_external_calls() { t [ ! -e "$tmp/external-calls" ]; }

for f in $(declare -F | awk '/ test_/{print $3}' | grep -v test_no_external_calls) test_no_external_calls; do "$f"; done
echo "dispatch-mode: $pass passed, $fail failed"; [ "$fail" -eq 0 ]
