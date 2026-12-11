#!/usr/bin/env bash
# Tests for skills/dispatch/scripts/queue-github-write.sh (phase 6, D12): the work queue written to GitHub Issues as the
# Dispatcher App. The real app-token.sh, trust-check.sh and kill-switch.sh run from a throwaway checkout; curl, openssl
# and gh are stubs. The gh stub is a small fake GitHub (issues, labels, milestones, comments and dependencies live in
# files) that logs every call, so a test can say "this run wrote nothing". No network, no secrets.
# Usage: bash tests/queue-github-write.test.sh
set -euo pipefail
unset BASH_ENV ENV; export -n PS4 2>/dev/null || true   # deterministic: the script refuses these
export FACTORY_TESTING=1                                 # the token script honours FACTORY_* overrides only under this flag
here="$(cd "$(dirname "$0")/.." && pwd)"
src="$here/skills/dispatch/scripts/queue-github-write.sh"
tmp="$(cd "$(mktemp -d)" && pwd -P)"; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
t() { if "$@"; then pass=$((pass+1)); else echo "  FAIL: line ${BASH_LINENO[0]}: $*"; fail=$((fail+1)); fi; }
realjq="$(command -v jq)"

# ---- a throwaway checkout: the script under test plus the real scripts it calls
fr="$tmp/fr"; cfg="$tmp/cfg"; S="$tmp/state"
mkdir -p "$fr/scripts" "$fr/ops" "$fr/skills/dispatch/scripts" "$fr/skills/kill-switch/scripts" "$tmp/bin" "$cfg" "$S"
cp "$here/scripts/app-token.sh" "$here/scripts/trust-check.sh" "$fr/scripts/"
cp "$here/skills/kill-switch/scripts/kill-switch.sh" "$fr/skills/kill-switch/scripts/"
[ ! -f "$src" ] || cp "$src" "$fr/skills/dispatch/scripts/"
qw="$fr/skills/dispatch/scripts/queue-github-write.sh"; ks="$fr/skills/kill-switch/scripts/kill-switch.sh"
printf '# header\nFactory\tsaltylvn/the-factory\t.\tbash scripts/check.sh\tready\t-\nframe\tsaltylvn/frame\tprojects/frame\t-\tready\t-\nWar Room\tsaltylvn/the-war-room\tprojects/war-room\t-\tready\t-\n' > "$fr/ops/projects.tsv"
printf 'FACTORY_APP_ID=77\nFACTORY_APP_INSTALLATION_ID=88\n' > "$cfg/app-dispatch.env"; echo "fake key" > "$cfg/app-dispatch.pem"
chmod 600 "$cfg"/*
TOKEN="tok-DISPATCH-0123456789"; export TOKEN
export FACTORY_ROOT="$fr" FACTORY_CONFIG_DIR="$cfg" FACTORY_GH_OWNER=saltylvn
# kill-switch.sh on/off also post a mirror comment through the queue writer (phase 7); here that must not reach the writer under test, so a no-op stands in
printf '#!/usr/bin/env bash\nexit 0\n' > "$tmp/no-mirror.sh"; export QUEUE_WRITER="$tmp/no-mirror.sh"

cat > "$tmp/bin/openssl" <<'EOF'
#!/usr/bin/env bash
case "$1" in base64) base64 | tr -d '\n' ;; dgst) /bin/cat >/dev/null; printf 'sig' ;; *) exit 1 ;; esac
EOF
cat > "$tmp/bin/curl" <<EOF
#!/usr/bin/env bash
{ printf '%s\n' "\$@"; /bin/cat; } > "$tmp/curl.log"
[ ! -e "$tmp/api-fail" ] || exit 22
printf '{"token":"%s"}' "\$TOKEN"
EOF
# jq shim: logs every argument (issue text must never be one), then runs the real jq
printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$@" >> "%s/jq.argv"\nexec "%s" "$@"\n' "$tmp" "$realjq" > "$tmp/bin/jq"

# gh stub = a fake GitHub for repos/saltylvn/the-factory. Trust lookups go to the shared fixture. Every other call is
# logged ("METHOD path" in calls.log; writes also in writes.log with the stdin JSON in bodies.log) with its argv, the
# NAMES of its environment and the token it was given. State: issues.json, labels.json, milestones.json,
# comments-N.json, deps-N.json. Switches (files in the state dir): pages (--paginate prints one array per element),
# fail-all, fail-on (one glob per line, matched against "METHOD path"), garbage, empty.
{ echo '#!/usr/bin/env bash'; echo "S='$S'; HERE='$here'; JQ='$realjq'"; cat <<'EOF'
for a in "$@"; do case "$a" in repos/*/contents/*) exec bash "$HERE/tests/fixtures/gh-trust.sh" "$@" ;; esac; done
[ "${1:-}" = api ] || { echo "gh stub: unexpected: $*" >&2; exit 1; }; shift
m=GET; p=""; pag=""; inp=""
while [ $# -gt 0 ]; do case "$1" in
  --hostname) [ "${2:-}" = github.com ] || exit 1; shift 2 ;;
  --paginate) pag=1; shift ;; --method) m="$2"; shift 2 ;; --input) [ "${2:-}" = - ] || exit 1; inp=1; shift 2 ;;
  *) p="$1"; shift ;; esac; done
printf '%s\n' "api $m $p" >> "$S/argv.log"
/usr/bin/env | /usr/bin/cut -d= -f1 | /usr/bin/grep -vxE '_|PWD|OLDPWD|SHLVL' | /usr/bin/sort | /usr/bin/tr '\n' ' ' >> "$S/envnames"; echo >> "$S/envnames"
printf '%s\n' "${GH_TOKEN:-}" >> "$S/tokens"
body=""; [ -z "$inp" ] || body="$(/bin/cat)"
echo "$m $p" >> "$S/calls.log"
[ "$m" = GET ] || { echo "$m $p" >> "$S/writes.log"; printf '%s\n' "$body" >> "$S/bodies.log"; }
fail() { echo "gh: HTTP ${1:-502}" >&2; exit 1; }
[ ! -e "$S/fail-all" ] || fail
if [ -e "$S/fail-on" ]; then while IFS= read -r g; do case "$m $p" in $g) fail ;; esac; done < "$S/fail-on"; fi
[ ! -e "$S/garbage" ] || { echo '<html>nope</html>'; exit 0; }
[ ! -e "$S/empty" ] || exit 0
q="${p%%\?*}"; r="${q#repos/saltylvn/the-factory/}"; [ "$r" != "$q" ] || fail 404
upd() { "$JQ" "$@" "$f" > "$S/.tmp" && mv "$S/.tmp" "$f"; }
out_list() { if [ -n "$pag" ] && [ -e "$S/pages" ]; then "$JQ" -c 'if length == 0 then [] else (.[] | [.]) end' "$1"; else "$JQ" -c . "$1"; fi; }
nextnum() { "$JQ" -r '([.[].number] | max // 0) + 1' "$1"; }
case "$m $r" in
  "GET labels") out_list "$S/labels.json" ;;
  "POST labels") f="$S/labels.json"; upd --argjson b "$body" '. + [$b]'; echo "$body" ;;
  "GET milestones") out_list "$S/milestones.json" ;;
  "POST milestones") f="$S/milestones.json"; n="$(nextnum "$f")"; upd --argjson b "$body" --argjson n "$n" '. + [$b + {number: $n}]'; "$JQ" -c ".[] | select(.number == $n)" "$f" ;;
  "GET issues") st=all; case "$p" in *state=open*) st=open ;; *state=closed*) st=closed ;; esac        # the query's state= is honoured, as GitHub does
    "$JQ" --arg st "$st" '[.[] | select($st == "all" or .state == $st)]' "$S/issues.json" > "$S/.flt"; out_list "$S/.flt" ;;
  "POST issues") f="$S/issues.json"; n="$(nextnum "$f")"
    upd --argjson b "$body" --argjson n "$n" '. + [{number: $n, id: ($n + 5000), title: $b.title, body: $b.body, state: "open", state_reason: null,
        labels: [$b.labels[] | {name: .}], milestone: ($b.milestone // null)}]'
    [ ! -e "$S/drop-labels" ] || upd "map(if .number == $n then .labels = [] else . end)"      # switch: labels the actor may not set are dropped
    "$JQ" -c ".[] | select(.number == $n)" "$f" ;;
  "GET issues/"*/comments|"POST issues/"*/comments) n="${r#issues/}"; n="${n%%/*}"; f="$S/comments-$n.json"; [ -f "$f" ] || echo '[]' > "$f"
    if [ "$m" = POST ]; then upd --argjson b "$body" '. + [{body: $b.body}]'; echo '{"id":1}'; else out_list "$f"; fi ;;
  "GET issues/"*/dependencies/blocked_by|"POST issues/"*/dependencies/blocked_by) n="${r#issues/}"; n="${n%%/*}"; f="$S/deps-$n.json"; [ -f "$f" ] || echo '[]' > "$f"
    if [ "$m" = POST ]; then
      add="$("$JQ" -c --argjson b "$body" '.[] | select(.id == $b.issue_id)' "$S/issues.json")"; [ -n "$add" ] || fail 422
      upd --argjson a "$add" '. + [$a]'; echo "$add"; else out_list "$f"; fi ;;
  "GET issues/"[0-9]*|"PATCH issues/"[0-9]*)
    n="${r#issues/}"; [[ "$n" =~ ^[0-9]+$ ]] || fail 404; f="$S/issues.json"
    [ "$("$JQ" "[.[] | select(.number == $n)] | length" "$f")" = 1 ] || fail 404
    if [ "$m" = PATCH ]; then upd --argjson b "$body" "map(if .number == $n then . + \$b else . end)"; fi
    "$JQ" -c ".[] | select(.number == $n)" "$f" ;;
  "PUT issues/"*/labels) n="${r#issues/}"; n="${n%%/*}"; f="$S/issues.json"
    [ "$("$JQ" "[.[] | select(.number == $n)] | length" "$f")" = 1 ] || fail 404
    upd --argjson b "$body" "map(if .number == $n then .labels = [\$b.labels[] | {name: .}] else . end)"; "$JQ" -c ".[] | select(.number == $n) | .labels" "$f" ;;
  *) echo "gh stub: unexpected $m $r" >&2; exit 1 ;;
esac
EOF
} > "$tmp/bin/gh"
chmod +x "$tmp/bin/"*
export PATH="$tmp/bin:$PATH"

# ---- helpers
fresh() { rm -rf "$S"; mkdir -p "$S"; echo '[]' > "$S/issues.json"; echo '[]' > "$S/labels.json"; echo '[]' > "$S/milestones.json"
          rm -f "$tmp/curl.log" "$tmp/jq.argv" "$tmp/out" "$tmp/err"; bash "$ks" off >/dev/null; IN=""; }
w() { set +e; bash "$qw" "$@" >"$tmp/out" 2>"$tmp/err" <<<"$IN"; rc=$?; set -e
  [ -z "${DBG:-}" ] || [ "$rc" -eq 0 ] || { echo "DBG rc=$rc: $*" >&2; /bin/cat "$tmp/err" >&2; }; }                 # runs the writer; stdin = $IN; sets $rc
# fresh_q: a fresh store whose labels are what `setup` leaves behind, plus agent-ok and one 50-character label
fresh_q() { fresh; jq -n '[("backlog","todo","in-progress","in-review","needs-commander") | {name: "state:\(.)"}]
    + [("urgent","high","medium","low") | {name: "priority:\(.)"}] + [("Factory","frame","War Room") | {name: "project:\(.)"}]
    + [{name: "agent-ok"}, {name: ([range(50) | "a"] | join(""))}]' > "$S/labels.json"; }
wraw() { printf '%s' "$IN" > "$tmp/in"; set +e; bash "$qw" "$@" >"$tmp/out" 2>"$tmp/err" <"$tmp/in"; rc=$?; set -e; }   # stdin = $IN byte for byte
nowrites() { [ ! -s "$S/writes.log" ]; }
nocalls() { [ ! -e "$S/calls.log" ]; }
nomint() { [ ! -e "$tmp/curl.log" ]; }
wrote() { grep -qxF "$1" "$S/writes.log"; }
nwrites() { local c=0; [ ! -s "$S/writes.log" ] || c="$(wc -l < "$S/writes.log" | tr -d ' ')"; [ "$c" -eq "$1" ]; }
out() { [ "$(cat "$tmp/out")" = "$1" ]; }
outempty() { [ ! -s "$tmp/out" ]; }
# iss <n> <open|closed> <reason|-> <body> <label>... : seed an issue
iss() { local n="$1" st="$2" rs="$3" bd="$4"; shift 4
  jq -c --argjson n "$n" --arg st "$st" --arg rs "$rs" --arg bd "$bd" --args '. + [{number: $n, id: ($n + 5000), title: "t", body: $bd, state: $st,
    state_reason: (if $rs == "-" then null else $rs end), labels: ($ARGS.positional | map({name: .})), milestone: null}]' "$@" < "$S/issues.json" > "$S/.t" && mv "$S/.t" "$S/issues.json"; }
pr() { jq -c --argjson n "$1" '. + [{number: $n, id: ($n + 5000), title: "pr", body: "", state: "open", state_reason: null, labels: [], pull_request: {}}]' "$S/issues.json" > "$S/.t" && mv "$S/.t" "$S/issues.json"; }   # pr <n>: seed a pull request
issue() { jq -c ".[] | select(.number == $1)" "$S/issues.json"; }
labels_of() { jq -c "[.[] | select(.number == $1) | .labels[].name]" "$S/issues.json"; }
field() { jq -r ".[] | select(.number == $1) | .$2" "$S/issues.json"; }
GOOD='{"title":"Add the thing","body":"Why and what.","labels":["state:backlog","project:Factory","priority:high","agent-ok"]}'

# ===================================================================== setup
fresh
printf '[{"name":"state:todo"},{"name":"project:factory"},{"name":"agent-ok"}]' > "$S/labels.json"
w setup
t [ "$rc" -eq 0 ]; t out ok
t nwrites 10                                                                  # 5 states + 4 priorities + 3 projects = 12, two exist (case-insensitively)
t wrote "POST repos/saltylvn/the-factory/labels"
t grep -qF '"name":"project:War Room"' "$S/bodies.log"                           # a name with a space
t grep -qF '"name":"state:needs-commander"' "$S/bodies.log"; t grep -qF '"name":"priority:urgent"' "$S/bodies.log"
t bash -c '! grep -qF "state:todo" "$1/bodies.log" && ! grep -qiF "project:factory" "$1/bodies.log"' _ "$S"   # existing ones are left alone
t [ "$("jq" -c '.[] | select(.name == "project:frisco")' "$S/labels.json" | wc -l | tr -d ' ')" -eq 0 ]   # the registry names frame, not frisco
t [ "$(jq -r '.[] | select(.name == "project:frame") | .color + .description' "$S/labels.json" | wc -c | tr -d ' ')" -gt 8 ]   # color and description are sent
rm -f "$S/writes.log" "$S/calls.log"
w setup; t [ "$rc" -eq 0 ]; t out ok; t nowrites                                  # idempotent
fresh; touch "$S/pages"; w setup; t [ "$rc" -eq 0 ]; t nwrites 12; rm -f "$S/writes.log"; w setup; t nowrites   # pages are joined
t grep -q '/app/installations/88/access_tokens$' "$tmp/curl.log"                  # the Dispatcher App's installation
t grep -qF '"permissions":{"issues":"write"}' "$tmp/curl.log"                     # least privilege

# ===================================================================== move
fresh; iss 5 open - "text" state:todo project:Factory agent-ok priority:high
w move GH-5 in-progress
t [ "$rc" -eq 0 ]; t out ok; t nwrites 1; t wrote "PUT repos/saltylvn/the-factory/issues/5/labels"
t [ "$(labels_of 5)" = '["project:Factory","agent-ok","priority:high","state:in-progress"]' ]
t [ "$(field 5 state)" = open ]
rm -f "$S/writes.log"; w move GH-5 in-progress; t [ "$rc" -eq 0 ]; t out ok; t nowrites       # idempotent
for s in backlog todo in-review needs-commander; do w move GH-5 "$s"; t [ "$rc" -eq 0 ]; t [ "$(jq -r '.[0]' <<<"$(labels_of 5)" >/dev/null; labels_of 5 | jq -r '[.[] | select(startswith("state:"))] | join(",")')" = "state:$s" ]; done
# done: closed as completed, no state label left, other labels kept
rm -f "$S/writes.log"; w move GH-5 'done'
t [ "$rc" -eq 0 ]; t out ok; t [ "$(field 5 state)" = closed ]; t [ "$(field 5 state_reason)" = completed ]
t [ "$(labels_of 5)" = '["project:Factory","agent-ok","priority:high"]' ]
t [ "$(sed -n 1p "$S/writes.log")" = "PATCH repos/saltylvn/the-factory/issues/5" ]; t [ "$(sed -n 2p "$S/writes.log")" = "PUT repos/saltylvn/the-factory/issues/5/labels" ]
rm -f "$S/writes.log"; w move GH-5 'done'; t [ "$rc" -eq 0 ]; t nowrites
# closed as completed -> canceled changes the reason only
w move GH-5 canceled; t [ "$rc" -eq 0 ]; t [ "$(field 5 state_reason)" = not_planned ]; t nwrites 1
# canceled from open, with a state label
iss 6 open - "x" state:backlog project:frame
w move GH-6 canceled; t [ "$rc" -eq 0 ]; t [ "$(field 6 state)" = closed ]; t [ "$(field 6 state_reason)" = not_planned ]; t [ "$(labels_of 6)" = '["project:frame"]' ]
# moving a closed ticket back reopens it, then labels it (in that order)
rm -f "$S/writes.log"; w move GH-5 todo
t [ "$rc" -eq 0 ]; t [ "$(field 5 state)" = open ]; t [ "$(labels_of 5)" = '["project:Factory","agent-ok","priority:high","state:todo"]' ]
t [ "$(sed -n 1p "$S/writes.log")" = "PATCH repos/saltylvn/the-factory/issues/5" ]; t [ "$(sed -n 2p "$S/writes.log")" = "PUT repos/saltylvn/the-factory/issues/5/labels" ]
t grep -qF '{"state":"open"}' "$S/bodies.log"
# two state labels collapse to the target one
iss 7 open - "x" state:todo state:in-review project:frame
w move GH-7 in-progress; t [ "$rc" -eq 0 ]; t [ "$(labels_of 7)" = '["project:frame","state:in-progress"]' ]
# a pull request is not a ticket (exit 2, no write); a missing issue fails closed (exit 8, nothing printed)
jq -c '. + [{number: 8, id: 5008, title: "pr", body: "", state: "open", state_reason: null, labels: [], pull_request: {}}]' "$S/issues.json" > "$S/.t" && mv "$S/.t" "$S/issues.json"
rm -f "$S/writes.log"; w move GH-8 todo; t [ "$rc" -eq 2 ]; t nowrites; t outempty
w move GH-99 todo; t [ "$rc" -eq 8 ]; t nowrites; t outempty
for s in 'todo in-progress' 'needs-commander done' 'in-review done canceled' ' todo' 'todo ' 'to' ''; do fresh; iss 5 open - x state:todo project:frame; w move GH-5 "$s"; t [ "$rc" -eq 2 ]; t nocalls; t nomint; done
# the label PUT fails after the PATCH: exit 8, nothing printed; a retry finishes the job
iss 9 open - "x" state:todo project:frame
echo 'PUT *' > "$S/fail-on"; w move GH-9 'done'; t [ "$rc" -eq 8 ]; t outempty; t [ "$(field 9 state)" = closed ]
rm -f "$S/fail-on"; w move GH-9 'done'; t [ "$rc" -eq 0 ]; t out ok; t [ "$(labels_of 9)" = '["project:frame"]' ]

# ===================================================================== comment
fresh; iss 5 open - x state:todo project:frame; BODY=$'Verdict "x" `y` $HOME\n  indented \\ back\nlast line'
IN="$BODY"; wraw comment GH-5 round-1:a
t [ "$rc" -eq 0 ]; t out posted; t nwrites 1; t wrote "POST repos/saltylvn/the-factory/issues/5/comments"
t [ "$(jq -r '.[0].body' "$S/comments-5.json"; echo x)" = "$(printf '%s\n\n<!-- factory-key: round-1:a -->\nx' "$BODY")" ]
rm -f "$S/writes.log"; IN="$BODY"; wraw comment GH-5 round-1:a; t [ "$rc" -eq 0 ]; t out exists; t nowrites     # same key: nothing written
IN="$BODY"; wraw comment GH-5 round-1:b; t out posted                                                          # another key posts
IN="$BODY"; wraw comment GH-5 round-1; t out posted                                                            # a key that prefixes another is not that key
t [ "$(jq length "$S/comments-5.json")" -eq 3 ]
# the marker on a later page is found; trailing blank lines are dropped
fresh; iss 5 open - x state:todo project:frame; touch "$S/pages"; echo '[{"body":"a"},{"body":null},{"body":"b\n\n<!-- factory-key: k9 -->"}]' > "$S/comments-5.json"
IN="x"; w comment GH-5 k9; t out exists; t nowrites
IN=$'hello\n\n\n'; wraw comment GH-5 k10; t out posted; t [ "$(jq -r '.[3].body' "$S/comments-5.json")" = $'hello\n\n<!-- factory-key: k10 -->' ]
# bad input: nothing minted, nothing written
fresh; iss 5 open - x state:todo project:frame
for bad in "" "   " $'\n\n'; do IN="$bad"; wraw comment GH-5 k1; t [ "$rc" -eq 2 ]; t nomint; t nocalls; done
IN="$(head -c 60001 /dev/zero | tr '\0' a)"; wraw comment GH-5 k1; t [ "$rc" -eq 2 ]; t nomint; t nocalls
IN="$(head -c 60000 /dev/zero | tr '\0' a)"; wraw comment GH-5 k1; t [ "$rc" -eq 0 ]; t out posted
# a pull request is not a ticket: exit 2, the issue is read and nothing else (no comment list, no POST), nothing printed;
# a missing issue fails closed (exit 8); a closed ticket takes a comment
pr 8; rm -f "$S/writes.log" "$S/calls.log"; IN="$BODY"; wraw comment GH-8 pr-1
t [ "$rc" -eq 2 ]; t nowrites; t outempty; t grep -q 'GH-8 is a pull request' "$tmp/err"
t [ "$(cat "$S/calls.log")" = "GET repos/saltylvn/the-factory/issues/8" ]; t [ ! -e "$S/comments-8.json" ]
IN="$BODY"; wraw comment GH-99 k1; t [ "$rc" -eq 8 ]; t nowrites; t outempty
iss 12 closed completed x project:frame; IN="$BODY"; wraw comment GH-12 closed-1; t [ "$rc" -eq 0 ]; t out posted

# ===================================================================== create
fresh_q; IN="$GOOD"; w create plan-1:t1
t [ "$rc" -eq 0 ]; t out GH-1
t [ "$(field 1 title)" = "Add the thing" ]; t [ "$(field 1 body)" = $'Why and what.\n\n<!-- factory-key: plan-1:t1 -->' ]
t [ "$(labels_of 1)" = '["state:backlog","project:Factory","priority:high","agent-ok"]' ]
t nwrites 1
rm -f "$S/writes.log"; IN="$GOOD"; w create plan-1:t1; t [ "$rc" -eq 0 ]; t out GH-1; t nowrites                 # idempotent
IN="$GOOD"; w create plan-1:t2; t out GH-2                                                                    # another key, another issue
# the marker in a CLOSED issue (and in a later page) still answers; a pull request carrying it does not
iss 9 closed completed $'old\n\n<!-- factory-key: k-old -->' project:Factory
rm -f "$S/writes.log"; IN="$GOOD"; w create k-old; t out GH-9; t nowrites
touch "$S/pages"; IN="$GOOD"; w create k-old; t out GH-9; t nowrites; rm -f "$S/pages"
jq -c '. + [{number: 10, id: 5010, title: "pr", body: "<!-- factory-key: k-pr -->", state: "open", state_reason: null, labels: [], pull_request: {}}]' "$S/issues.json" > "$S/.t" && mv "$S/.t" "$S/issues.json"
IN="$GOOD"; w create k-pr; t [ "$rc" -eq 0 ]; t out GH-11
# a milestone: found by title (open or closed) or created once
fresh_q; IN="$(jq -c '. + {milestone: "Phase 6"}' <<<"$GOOD")"; w create m1
t [ "$rc" -eq 0 ]; t out GH-1; t [ "$(sed -n 1p "$S/writes.log")" = "POST repos/saltylvn/the-factory/milestones" ]; t [ "$(sed -n 2p "$S/writes.log")" = "POST repos/saltylvn/the-factory/issues" ]
t [ "$(field 1 milestone)" = 1 ]
rm -f "$S/writes.log"; IN="$(jq -c '. + {milestone: "Phase 6"}' <<<"$GOOD")"; w create m2; t out GH-2; t nwrites 1; t [ "$(field 2 milestone)" = 1 ]
# the body is built from the JSON on stdin: nothing of it is an argument of jq or gh
fresh_q; IN="$(jq -c '. + {body: "SECRETBODYTEXT $(x) `y`", title: "SECRETTITLETEXT", milestone: "SECRETMILESTONE"}' <<<"$GOOD")"; rm -f "$tmp/jq.argv"; w create k5
t [ "$rc" -eq 0 ]
t bash -c '! grep -qE "SECRET" "$1" "$2"' _ "$tmp/jq.argv" "$S/argv.log"
t grep -qF 'SECRETBODYTEXT' "$S/bodies.log"
# validation: every bad input exits 2 before any token is minted or any write
bad_create() { fresh_q; IN="$1"; w create k1; t [ "$rc" -eq 2 ]; t nomint; t nocalls; t outempty; }
L='"state:backlog","project:Factory"'
bad_create 'not json'; bad_create '[]'; bad_create '{}'
bad_create "{\"title\":\"\",\"body\":\"b\",\"labels\":[$L]}"
bad_create "{\"title\":\"   \",\"body\":\"b\",\"labels\":[$L]}"
bad_create "{\"title\":\"a\\nb\",\"body\":\"b\",\"labels\":[$L]}"
bad_create "{\"title\":\"a\\rb\",\"body\":\"b\",\"labels\":[$L]}"
bad_create "{\"title\":5,\"body\":\"b\",\"labels\":[$L]}"
bad_create "{\"title\":\"$(head -c 257 /dev/zero | tr '\0' a)\",\"body\":\"b\",\"labels\":[$L]}"
bad_create "{\"title\":\"t\",\"labels\":[$L]}"
bad_create "{\"title\":\"t\",\"body\":5,\"labels\":[$L]}"
bad_create "{\"title\":\"t\",\"body\":\"$(head -c 60001 /dev/zero | tr '\0' a)\",\"labels\":[$L]}"
bad_create '{"title":"t","body":"b"}'
bad_create '{"title":"t","body":"b","labels":"state:todo"}'
bad_create '{"title":"t","body":"b","labels":["project:Factory"]}'                                                 # no state
bad_create '{"title":"t","body":"b","labels":["state:todo","state:backlog","project:Factory"]}'                      # two states
bad_create '{"title":"t","body":"b","labels":["state:done","project:Factory"]}'                                     # not an open state
bad_create '{"title":"t","body":"b","labels":["state:todo"]}'                                                       # no project
bad_create '{"title":"t","body":"b","labels":["state:todo","project:nope"]}'                                        # not in the registry
bad_create '{"title":"t","body":"b","labels":["state:todo","project:Factory","project:frame"]}'
bad_create '{"title":"t","body":"b","labels":["state:todo","project:Factory","priority:high","priority:low"]}'
bad_create '{"title":"t","body":"b","labels":["state:todo","project:Factory","priority:critical"]}'
bad_create '{"title":"t","body":"b","labels":["state:todo","project:Factory","bad!label"]}'
bad_create '{"title":"t","body":"b","labels":["state:todo","project:Factory","a\nb"]}'
bad_create '{"title":"t","body":"b","labels":["state:todo\n","project:Factory"]}'                                    # a trailing newline is not a label
bad_create '{"title":"t","body":"b","labels":["state:todo","project:Factory","agent-ok","agent-ok"]}'               # duplicate
bad_create '{"title":"t","body":"b","labels":["state:todo","project:Factory","-lead"]}'
bad_create "{\"title\":\"t\",\"body\":\"b\",\"labels\":[$L,\"$(head -c 51 /dev/zero | tr '\0' a)\"]}"
bad_create "{\"title\":\"t\",\"body\":\"b\",\"labels\":[$L],\"milestone\":\"a\\nb\"}"
bad_create "{\"title\":\"t\",\"body\":\"b\",\"labels\":[$L],\"milestone\":\"$(head -c 101 /dev/zero | tr '\0' a)\"}"
bad_create "{\"title\":\"t\",\"body\":\"b\",\"labels\":[$L],\"milestone\":5}"
bad_create "{\"title\":\"t\",\"body\":\"b\",\"labels\":[$L],\"milestone\":\"\"}"
# boundary values that are fine
fresh_q; IN="{\"title\":\"$(head -c 256 /dev/zero | tr '\0' a)\",\"body\":\"\",\"labels\":[\"state:needs-commander\",\"project:War Room\",\"priority:low\",\"$(head -c 50 /dev/zero | tr '\0' a)\"]}"
w create k1; t [ "$rc" -eq 0 ]; t out GH-1; t [ "$(labels_of 1 | jq -r '.[1]')" = "project:War Room" ]

# labels: a label that does not exist yet is made BEFORE the issue; a standard one is never guessed (run setup); a label GitHub
# drops from the new issue is a failure, not a silent gap
fresh_q; IN="$(jq -c '.labels += ["feature","Bug"]' <<<"$GOOD")"; w create l1
t [ "$rc" -eq 0 ]; t out GH-1; t nwrites 3
t [ "$(sed -n 1p "$S/writes.log")" = "POST repos/saltylvn/the-factory/labels" ]; t [ "$(sed -n 2p "$S/writes.log")" = "POST repos/saltylvn/the-factory/labels" ]
t [ "$(sed -n 3p "$S/writes.log")" = "POST repos/saltylvn/the-factory/issues" ]
t grep -qF '"name":"feature"' "$S/bodies.log"; t grep -qF '"name":"Bug"' "$S/bodies.log"
rm -f "$S/writes.log"; IN="$(jq -c '.labels += ["feature","bug"]' <<<"$GOOD")"; w create l2; t [ "$rc" -eq 0 ]; t nwrites 1   # exist now (case-insensitively): only the issue
fresh; IN="$GOOD"; w create l3; t [ "$rc" -eq 8 ]; t nowrites; t outempty; t grep -q 'run setup first' "$tmp/err"            # no labels at all: setup was not run
fresh_q; touch "$S/drop-labels"; IN="$GOOD"; w create l4; t [ "$rc" -eq 8 ]; t outempty; t grep -q 'missing a label' "$tmp/err"
rm -f "$S/drop-labels"

# ===================================================================== block
fresh; iss 3 open - x state:todo project:frame; iss 4 open - x state:todo project:frame
w block GH-3 GH-4
t [ "$rc" -eq 0 ]; t out linked; t nwrites 1; t wrote "POST repos/saltylvn/the-factory/issues/3/dependencies/blocked_by"
t [ "$(tail -1 "$S/bodies.log")" = '{"issue_id":5004}' ]                                                          # the numeric id, not the number
rm -f "$S/writes.log"; w block GH-3 GH-4; t [ "$rc" -eq 0 ]; t out exists; t nowrites
touch "$S/pages"; w block GH-3 GH-4; t out exists; t nowrites; rm -f "$S/pages"
w block GH-4 GH-3; t out linked                                                                                  # the other way round is another link
w block GH-3 GH-3; t [ "$rc" -eq 2 ]; t outempty
w block GH-3 GH-99; t [ "$rc" -eq 8 ]; t outempty
jq -c '. + [{number: 8, id: 5008, title: "pr", body: "", state: "open", state_reason: null, labels: [], pull_request: {}}]' "$S/issues.json" > "$S/.t" && mv "$S/.t" "$S/issues.json"
rm -f "$S/writes.log"; w block GH-3 GH-8; t [ "$rc" -eq 2 ]; t nowrites
# GH-<a> must be a ticket too: a pull request there is refused (exit 2, no POST, nothing printed); a missing one fails closed
rm -f "$S/writes.log" "$S/calls.log"; w block GH-8 GH-3; t [ "$rc" -eq 2 ]; t nowrites; t outempty; t grep -q 'GH-8 is a pull request' "$tmp/err"
w block GH-99 GH-3; t [ "$rc" -eq 8 ]; t nowrites; t outempty
# an issue cannot block itself: a usage error (exit 2) before the kill switch, the token and any gh call
fresh; iss 5 open - x state:todo project:frame; w block GH-5 GH-5
t [ "$rc" -eq 2 ]; t nomint; t nocalls; t outempty; t grep -q 'cannot block itself' "$tmp/err"
# the link is looked up by the global id, not the number: another repository's issue can carry the same number
fresh; iss 3 open - x state:todo project:frame; iss 4 open - x state:todo project:frame
echo '[{"number":4,"id":9999,"state":"open","repository_url":"https://api.github.com/repos/saltylvn/other"}]' > "$S/deps-3.json"
w block GH-3 GH-4
t [ "$rc" -eq 0 ]; t out linked; t nwrites 1; t wrote "POST repos/saltylvn/the-factory/issues/3/dependencies/blocked_by"; t [ "$(tail -1 "$S/bodies.log")" = '{"issue_id":5004}' ]
rm -f "$S/writes.log"; w block GH-3 GH-4; t [ "$rc" -eq 0 ]; t out exists; t nowrites                              # now the list holds the right id
fresh; iss 3 open - x state:todo project:frame; iss 4 open - x state:todo project:frame
echo '[{"number":4,"id":9999},{"number":77,"id":5004}]' > "$S/deps-3.json"; w block GH-3 GH-4; t [ "$rc" -eq 0 ]; t out exists; t nowrites   # the id decides, whatever number the list shows
echo '[{"number":4,"id":9999},"x"]' > "$S/deps-3.json"; w block GH-3 GH-4; t [ "$rc" -eq 8 ]; t nowrites; t outempty; t grep -q 'unexpected dependency data' "$tmp/err"   # a non-object fails closed

# ===================================================================== usage
fresh
for args in "" "bogus" "setup x" "move" "move GH-1" "move GH-1 done extra" "move GH-1 Done" "move GH-1 open" "move 1 done" "move GH-0 done" "move GH-01 done" \
            "move GH-1/x done" "move GH-1 todo;x" "comment" "comment GH-1" "comment GH-1 bad/key" "comment GH-1 k extra" "create" "create bad/key" "create k extra" \
            "block" "block GH-1" "block GH-1 GH-1" "block GH-1 2" "block GH-1 GH-2 GH-3"; do
  # shellcheck disable=SC2086   # the words are split on purpose
  IN="$GOOD"; w $args; t [ "$rc" -eq 2 ]; t nomint; t nocalls; t outempty
done
k81="$(head -c 81 /dev/zero | tr '\0' k)"; IN="x"; w comment GH-1 "$k81"; t [ "$rc" -eq 2 ]
for sv in "BASH_ENV=$tmp/in" "ENV=$tmp/in" SHELLOPTS=xtrace BASHOPTS=extglob "PS4=+ "; do
  : > "$tmp/in"; set +e; env "$sv" bash "$qw" setup >"$tmp/out" 2>"$tmp/err"; rc=$?; set -e; t [ "$rc" -eq 2 ]; t nomint; t nocalls
done

# ===================================================================== kill switch, token, gh failures
fresh; iss 5 open - x state:todo project:frame
bash "$ks" on "test" >/dev/null
for args in "setup" "move GH-5 done" "comment GH-5 k" "create k" "block GH-5 GH-6"; do
  IN="$GOOD"; # shellcheck disable=SC2086
  w $args; t [ "$rc" -eq 3 ]; t nomint; t nocalls; t outempty
done
bash "$ks" off >/dev/null; w move GH-5 todo; t [ "$rc" -eq 0 ]
# no token (the token script fails, or has no key): exit 8, no gh call, nothing printed
fresh; iss 5 open - x state:todo project:frame
touch "$tmp/api-fail"; w move GH-5 'done'; rm -f "$tmp/api-fail"
t [ "$rc" -eq 8 ]; t nocalls; t outempty; t grep -q 'Dispatcher token missing' "$tmp/err"
mv "$cfg/app-dispatch.pem" "$cfg/k"; w move GH-5 'done'; mv "$cfg/k" "$cfg/app-dispatch.pem"; t [ "$rc" -eq 8 ]; t nocalls; t outempty
mv "$cfg/app-dispatch.env" "$cfg/k"; w setup; mv "$cfg/k" "$cfg/app-dispatch.env"; t [ "$rc" -eq 8 ]; t nocalls
# every op fails closed when gh fails, answers garbage, or answers nothing
fresh; iss 5 open - x state:todo project:frame; iss 6 open - x state:todo project:frame
for mode in fail-all garbage empty; do
  for args in "setup" "move GH-5 done" "comment GH-5 k" "create k" "block GH-5 GH-6"; do
    rm -f "$S/fail-all" "$S/garbage" "$S/empty"; touch "$S/$mode"; : > "$S/writes.log"; IN="$GOOD"
    # shellcheck disable=SC2086
    w $args; t [ "$rc" -eq 8 ]; t outempty; t nowrites; t bash -c '! grep -qF "$TOKEN" "$1"' _ "$tmp/err"
  done
done
rm -f "$S/fail-all" "$S/garbage" "$S/empty"
# a failing write after reads: exit 8, nothing printed
for spec in "POST *|setup" "POST *|comment GH-5 k" "POST *|create k" "POST *|block GH-5 GH-6" "PATCH *|move GH-5 done"; do
  fresh; iss 5 open - x state:todo project:frame; iss 6 open - x state:todo project:frame; echo "${spec%%|*}" > "$S/fail-on"; IN="$GOOD"
  # shellcheck disable=SC2086
  w ${spec#*|}; t [ "$rc" -eq 8 ]; t outempty
done

# ===================================================================== the token and the environment
fresh; iss 5 open - "$(printf 'x')" state:todo project:frame
IN="$GOOD"; rm -f "$tmp/jq.argv"
set +e
m=evil p=evil j=evil token=evil n=evil f=evil e=evil gpath=evil v=evil op=evil key=evil GH_HOST=evil.example GH_REPO=x/y GITHUB_TOKEN=other HTTPS_PROXY=http://127.0.0.1:9 \
  SSL_CERT_FILE=/nonexistent XDG_CONFIG_HOME=/nonexistent GH_TOKEN=other bash "$qw" move GH-5 'done' >"$tmp/out" 2>"$tmp/err" <<<""; rc=$?
set -e
t [ "$rc" -eq 0 ]; t out ok; t [ "$(field 5 state)" = closed ]
t [ "$(sort -u "$S/envnames")" = "GH_CONFIG_DIR GH_PROMPT_DISABLED GH_TOKEN HOME PATH " ]                          # five names, on every call
t [ "$(sort -u "$S/tokens")" = "$TOKEN" ]                                                                       # the minted token, never a caller's
t bash -c '! grep -qF "$TOKEN" "$1/out" "$1/err" "$1/state/argv.log" "$1/state/bodies.log" "$1/jq.argv"' _ "$tmp"   # never printed, never an argument
t bash -c '[ "$(grep -c . "$1/state/argv.log")" -ge 3 ]' _ "$tmp"
t grep -q 'api GET repos/saltylvn/the-factory/issues/5$' "$S/argv.log"                                           # reads go through the same helper
t [ ! -w /var/empty ]
# a function or variable exported by the caller cannot reach gh either
fresh; iss 5 open - x state:todo project:frame
set +e; bash -c 'f() { :; }; export -f f; bash "$1" move GH-5 done' _ "$qw" >"$tmp/out" 2>"$tmp/err"; rc=$?; set -e
t [ "$rc" -eq 8 ]; t nocalls                                                                                     # the token script refuses a caller with an exported function
# the script's own variable names, exported by the caller, change nothing
# a changed copy gets no token; so does the right script under another name
mod="$tmp/mod"; mkdir -p "$mod"; cp -R "$fr/scripts" "$fr/skills" "$fr/ops" "$mod/"; echo '# one changed line' >> "$mod/skills/dispatch/scripts/queue-github-write.sh"
set +e; bash "$mod/skills/dispatch/scripts/queue-github-write.sh" move GH-5 'done' >"$tmp/out" 2>"$tmp/err" <<<""; rc=$?; set -e
t [ "$rc" -eq 8 ]; t nocalls
cp "$qw" "$fr/skills/dispatch/scripts/other.sh"; set +e; bash "$fr/skills/dispatch/scripts/other.sh" move GH-5 'done' >"$tmp/out" 2>"$tmp/err" <<<""; rc=$?; set -e
t [ "$rc" -ne 0 ]; t nocalls; rm -f "$fr/skills/dispatch/scripts/other.sh"
# works by a relative path
fresh; iss 5 open - x state:todo project:frame
set +e; ( cd "$fr/skills/dispatch/scripts" && bash queue-github-write.sh move GH-5 'done' >"$tmp/out" 2>"$tmp/err" <<<"" ); rc=$?; set -e; t [ "$rc" -eq 0 ]

# ---- shipped file facts
t [ -f "$src" ]; t grep -qE '^case "\$BASH" in /opt/homebrew/bin/bash\|/usr/local/bin/bash\|/usr/bin/bash\|/bin/bash\) ;;' "$src"
t grep -q '"\$BASH" "\$root/scripts/app-token.sh" dispatch' "$src"
t bash -c '! grep -vE "^[[:space:]]*#" "$1" | grep -nE "(^|[[:space:]])(eval|source)([[:space:]]|\$)"' _ "$src"

# ===================================================================== the kill switch mirrors its on/off through this writer (phase 7, S4)
# The no-op stub steps aside: kill-switch.sh runs this real writer, which posts as the Dispatcher App (stubs here) to the fake GitHub.
# `on` posts BEFORE the flag exists (the writer refuses while it does) and `off` after it is gone; a second `on` is refused by the writer.
fresh; iss 189 open - "decision log" state:todo project:Factory
ksw() { set +e; QUEUE_WRITER="$qw" bash "$ks" "$@" >"$tmp/out" 2>"$tmp/err"; rc=$?; set -e; }
ksw on "mirror check"
t [ "$rc" -eq 0 ]; t [ ! -s "$tmp/err" ]; t out "KILL SWITCH on: mirror check"; t [ -f "$fr/.kill-switch" ]
t nwrites 1; t wrote "POST repos/saltylvn/the-factory/issues/189/comments"
t [ "$(jq 'length' "$S/comments-189.json")" -eq 1 ]
t [ "$(jq -r '.[0].body | split("\n")[0]' "$S/comments-189.json" | sed -E 's/ since=[0-9TZ:-]+$//')" = "[Commander] Kill switch on: mirror check" ]
t jq -e '.[0].body | test("\n<!-- factory-key: kill-switch-on-[0-9]+ -->$")' "$S/comments-189.json" >/dev/null
t [ -z "$(grep -h "$TOKEN" "$tmp/out" "$tmp/err" || true)" ]
ksw on "again"                       # the real writer refuses while the flag exists: one warning, the flag still updated, nothing more written
t [ "$rc" -eq 0 ]; t [ "$(wc -l < "$tmp/err" | tr -d ' ')" -eq 1 ]; t grep -q '^kill-switch: warning: ' "$tmp/err"; t grep -q '^reason=again$' "$fr/.kill-switch"
t nwrites 1
ksw off
t [ "$rc" -eq 0 ]; t [ ! -s "$tmp/err" ]; t out "Kill switch off. Agents may resume."; t [ ! -e "$fr/.kill-switch" ]
t nwrites 2; t [ "$(jq 'length' "$S/comments-189.json")" -eq 2 ]
t [ "$(jq -r '.[1].body | split("\n")[0]' "$S/comments-189.json" | sed -E 's/ since=[0-9TZ:-]+$//')" = "[Commander] Kill switch off" ]
t jq -e '.[1].body | test("\n<!-- factory-key: kill-switch-off-[0-9]+ -->$")' "$S/comments-189.json" >/dev/null

echo "queue-github-write: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
