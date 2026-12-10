#!/usr/bin/env bash
# Tests for scripts/verify-actors.sh (OPS-182 part 1): every claim kind ok/mismatch in both IDENTITY_MODEs,
# malformed input, and fail-closed registry rows. Throwaway registry, no network.
set -euo pipefail
unset BASH_ENV ENV; export -n PS4 2>/dev/null || true
here="$(cd "$(dirname "$0")/.." && pwd)"
export FACTORY_TESTING=1
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
t() { if "$@"; then pass=$((pass+1)); else echo "  FAIL: $*"; fail=$((fail+1)); fi; }
va="$here/scripts/verify-actors.sh"

# registry: the shipped one with the id columns (2-5) of some roles filled in
root="$tmp/root"; mkdir -p "$root/ops"; export FACTORY_ROOT="$root"
mkreg() { # role=login,ghid,appid,linearid ... -> $root/ops/identities.tsv
  awk -F'\t' -v OFS='\t' -v spec="$(IFS=';'; echo "$*")" '
    BEGIN { n = split(spec, s, ";"); for (i = 1; i <= n; i++) { split(s[i], kv, "="); split(kv[2], f, ","); m[kv[1]] = f[1] "\t" f[2] "\t" f[3] "\t" f[4] } }
    /^#/ || $0 == "" { print; next }
    $1 in m { split(m[$1], f, "\t"); $2 = f[1]; $3 = f[2]; $4 = f[3]; $5 = f[4] }
    { print }' "$here/ops/identities.tsv" > "$root/ops/identities.tsv"
}
full_reg() {
  mkreg "commander=tyler,5,-,u-cmd" "sentinel=sentinel-bot,111,222,lin-sent" "planner=planner-bot,121,122,lin-plan" "overwatch=ow-bot,131,132,lin-ow" "merger=merge-bot[bot],141,142,-" "breacher=breach-bot,151,152,lin-breach"
}
full_reg

# run <mode> <json> : sets $out (stdout) and $rc
run() { set +e; out="$(printf '%s' "$2" | IDENTITY_MODE="$1" bash "$va" 2>"$tmp/err")"; rc=$?; set -e; }
has() { grep -qx "$1" <<<"$out"; }
doc() { # <section> <object-json> -> full input for ticket OPS-9
  jq -nc --arg s "$1" --argjson o "$2" '{ticket:"OPS-9", comments:[], history:[], github:[]} | .[$s] = [$o]'
}
cm() { jq -nc --arg b "$1" --arg u "$2" --arg bot "$3" '{body:$b, userId:$u, botActorId:(if $bot=="" then null else $bot end), createdAt:"2026-12-09T10:00:00Z"}'; }

# ---- each comment claim kind: right actor ok, wrong actor mismatch (strict) / warn (legacy)
check_kind() { # <slug> <body> <good bot id> <good user id when no bot> <bad bot id>
  local slug="$1" body="$2" good="$3" gooduser="$4" bad="$5" d
  if [[ -n "$good" ]]; then d="$(doc comments "$(cm "$body" "u-x" "$good")")"; else d="$(doc comments "$(cm "$body" "$gooduser" "")")"; fi
  run strict "$d"; t has "IDENTITY=ok CLAIM=$slug TICKET=OPS-9"; t [ "$rc" -eq 0 ]
  run legacy "$d"; t has "IDENTITY=ok CLAIM=$slug TICKET=OPS-9"; t [ "$rc" -eq 0 ]
  d="$(doc comments "$(cm "$body" "u-x" "$bad")")"
  run strict "$d"; t has "IDENTITY=mismatch CLAIM=$slug TICKET=OPS-9"; t [ "$rc" -eq 1 ]
  run legacy "$d"; t has "IDENTITY=warn CLAIM=$slug TICKET=OPS-9"; t [ "$rc" -eq 0 ]
}
check_kind sentinel-round     "[Sentinel] Round 1/3 CHANGES"   lin-sent "" lin-plan
check_kind sentinel-readiness "[Sentinel] Readiness check"     lin-sent "" lin-plan
check_kind planner-readiness  "[Planner] Readiness: clarity=3" lin-plan "" lin-sent
check_kind commander-approval "[Commander] Human approval"     ""       u-cmd lin-sent
check_kind overwatch-decision "[Overwatch] Decision: merge"    lin-ow   "" lin-sent   # before the Overwatch cutover it is the report role

# a human user id (no bot actor) is read as the actor when botActorId is null
run strict "$(doc comments "$(cm "[Commander] Human approval" "u-x" "")")"; t has "IDENTITY=mismatch CLAIM=commander-approval TICKET=OPS-9"

# ---- Backlog->Todo move: the Commander ok, an agent mismatch; other moves are not claims
mv() { jq -nc --arg f "$1" --arg t "$2" --arg u "$3" --arg b "$4" '{fromState:$f, toState:$t, userId:$u, botActorId:(if $b=="" then null else $b end), createdAt:"2026-12-09T10:00:00Z"}'; }
run strict "$(doc history "$(mv Backlog Todo u-cmd "")")"; t has "IDENTITY=ok CLAIM=todo-move TICKET=OPS-9"
run legacy "$(doc history "$(mv Backlog Todo u-cmd "")")"; t has "IDENTITY=ok CLAIM=todo-move TICKET=OPS-9"
run strict "$(doc history "$(mv Backlog Todo u-x lin-plan)")"; t has "IDENTITY=mismatch CLAIM=todo-move TICKET=OPS-9"; t [ "$rc" -eq 1 ]
run legacy "$(doc history "$(mv Backlog Todo u-x lin-plan)")"; t has "IDENTITY=warn CLAIM=todo-move TICKET=OPS-9"; t [ "$rc" -eq 0 ]
run strict "$(doc history "$(mv Todo "In Progress" u-x lin-breach)")"; t [ -z "$out" ]; t [ "$rc" -eq 0 ]

# ---- GitHub merge (merger) and review (Sentinel round); the id wins over a spoofed login
gh() { jq -nc --arg k "$1" --arg b "$2" --arg l "$3" --argjson i "$4" '{kind:$k, body:$b, login:$l, id:$i, createdAt:"2026-12-09T10:00:00Z"}'; }
run strict "$(doc github "$(gh merge "" "merge-bot[bot]" 141)")"; t has "IDENTITY=ok CLAIM=merge TICKET=OPS-9"
run legacy "$(doc github "$(gh merge "" "merge-bot[bot]" 141)")"; t has "IDENTITY=ok CLAIM=merge TICKET=OPS-9"
run strict "$(doc github "$(gh merge "" "tyler" 5)")"; t has "IDENTITY=mismatch CLAIM=merge TICKET=OPS-9"; t [ "$rc" -eq 1 ]
run legacy "$(doc github "$(gh merge "" "tyler" 5)")"; t has "IDENTITY=warn CLAIM=merge TICKET=OPS-9"; t [ "$rc" -eq 0 ]
run strict "$(doc github "$(gh merge "" "merge-bot[bot]" 999)")"; t has "IDENTITY=mismatch CLAIM=merge TICKET=OPS-9"
# Sentinel finding (round 1): an App id is not a user id. An outsider whose GitHub user id equals a role's App id
# (222 = sentinel App, 142 = merger App in this fixture) must not pass as that role, even with the role's login.
run strict "$(doc github "$(gh review "[Sentinel] Round 2/3 APPROVE" "outsider" 222)")"; t has "IDENTITY=mismatch CLAIM=sentinel-round TICKET=OPS-9"; t [ "$rc" -eq 1 ]
run strict "$(doc github "$(gh review "[Sentinel] Round 2/3 APPROVE" "sentinel-bot" 222)")"; t has "IDENTITY=mismatch CLAIM=sentinel-round TICKET=OPS-9"
run strict "$(doc github "$(gh merge "" "outsider" 142)")"; t has "IDENTITY=mismatch CLAIM=merge TICKET=OPS-9"; t [ "$rc" -eq 1 ]
run legacy "$(doc github "$(gh merge "" "outsider" 142)")"; t has "IDENTITY=warn CLAIM=merge TICKET=OPS-9"
run strict "$(doc github "$(gh review "[Sentinel] Round 2/3 APPROVE" "sentinel-bot" 111)")"; t has "IDENTITY=ok CLAIM=sentinel-round TICKET=OPS-9"
run legacy "$(doc github "$(gh review "[Sentinel] Round 2/3 APPROVE" "sentinel-bot" 111)")"; t has "IDENTITY=ok CLAIM=sentinel-round TICKET=OPS-9"
run strict "$(doc github "$(gh review "[Sentinel] Round 2/3 APPROVE" "planner-bot" 121)")"; t has "IDENTITY=mismatch CLAIM=sentinel-round TICKET=OPS-9"
run legacy "$(doc github "$(gh review "[Sentinel] Round 2/3 APPROVE" "planner-bot" 121)")"; t has "IDENTITY=warn CLAIM=sentinel-round TICKET=OPS-9"
run strict "$(doc github "$(gh review "looks fine" "anyone" 9)")"; t [ -z "$out" ]; t [ "$rc" -eq 0 ]

# ---- mode handling: unset, empty and unknown modes fail closed as strict
d="$(doc comments "$(cm "[Sentinel] Round 1/3 CHANGES" u-x lin-plan)")"
set +e; out="$(printf '%s' "$d" | env -u IDENTITY_MODE bash "$va" 2>/dev/null)"; rc=$?; set -e
t has "IDENTITY=mismatch CLAIM=sentinel-round TICKET=OPS-9"; t [ "$rc" -eq 1 ]
run bogus "$d"; t has "IDENTITY=mismatch CLAIM=sentinel-round TICKET=OPS-9"; t [ "$rc" -eq 1 ]
run "" "$d"; t has "IDENTITY=mismatch CLAIM=sentinel-round TICKET=OPS-9"

# ---- several claims: one line each, in input order
multi="$(jq -nc --argjson a "$(cm "[Sentinel] Round 1/3 OK" u-x lin-sent)" --argjson b "$(cm "[Planner] Readiness: x" u-x lin-sent)" '{ticket:"OPS-9", comments:[$a,$b], history:[], github:[]}')"
run legacy "$multi"; t [ "$(wc -l <<<"$out" | tr -d ' ')" -eq 2 ]
t [ "$(sed -n 1p <<<"$out")" = "IDENTITY=ok CLAIM=sentinel-round TICKET=OPS-9" ]
t [ "$(sed -n 2p <<<"$out")" = "IDENTITY=warn CLAIM=planner-readiness TICKET=OPS-9" ]
run strict '{"ticket":"OPS-9","comments":[],"history":[],"github":[]}'; t [ -z "$out" ]; t [ "$rc" -eq 0 ]
run strict '{"ticket":"OPS-9"}'; t [ -z "$out" ]; t [ "$rc" -eq 0 ]

# ---- malformed input: exit 2, no output, never ok
for bad in '' 'not json' '[]' '{"comments":[]}' '{"ticket":"bad id","comments":[]}' '{"ticket":"OPS-9","comments":"x"}' \
           '{"ticket":"OPS-9","comments":[{"body":5}]}' '{"ticket":"OPS-9","comments":[{"body":"[Sentinel] Round 1","userId":1}]}' \
           '{"ticket":"OPS-9","history":[{"toState":"Todo"}]}' '{"ticket":"OPS-9","github":[{"kind":"push","login":"a","id":1}]}' \
           '{"ticket":"OPS-9","github":[{"kind":"merge"}]}'; do
  for m in strict legacy; do run "$m" "$bad"; t [ "$rc" -eq 2 ]; t [ -z "$out" ]; done
done

# ---- Overwatch Decision after the cutover belongs to the review role (sentinel row), not the report role
full_reg; sed -i.bak 's/9999-12-31T00:00:00Z/2026-12-01T00:00:00Z/g' "$root/ops/identities.tsv"
run strict "$(doc comments "$(cm "[Overwatch] Decision: merge" u-x lin-sent)")"; t has "IDENTITY=ok CLAIM=overwatch-decision TICKET=OPS-9"
run strict "$(doc comments "$(cm "[Overwatch] Decision: merge" u-x lin-ow)")"; t has "IDENTITY=mismatch CLAIM=overwatch-decision TICKET=OPS-9"

# ---- fail closed on the registry: an empty ("-") id row never verifies; a missing or invalid registry stops with exit 3
mkreg "commander=tyler,5,-,u-cmd"   # sentinel row left at "-"
run strict "$(doc comments "$(cm "[Sentinel] Round 1/3 OK" u-x lin-sent)")"; t has "IDENTITY=mismatch CLAIM=sentinel-round TICKET=OPS-9"
run strict "$(doc comments "$(cm "[Sentinel] Round 1/3 OK" u-x "-")")"; t has "IDENTITY=mismatch CLAIM=sentinel-round TICKET=OPS-9"
run strict "$(doc comments "$(cm "[Sentinel] Round 1/3 OK" "-" "")")"; t has "IDENTITY=mismatch CLAIM=sentinel-round TICKET=OPS-9"
run legacy "$(doc comments "$(cm "[Sentinel] Round 1/3 OK" "" "")")"; t has "IDENTITY=warn CLAIM=sentinel-round TICKET=OPS-9"
rm "$root/ops/identities.tsv"
run legacy "$(doc comments "$(cm "[Sentinel] Round 1/3 OK" u-x lin-sent)")"; t [ "$rc" -eq 3 ]; t [ -z "$out" ]
printf 'garbage\n' > "$root/ops/identities.tsv"
run legacy "$(doc comments "$(cm "[Sentinel] Round 1/3 OK" u-x lin-sent)")"; t [ "$rc" -eq 3 ]; t [ -z "$out" ]

echo "verify-actors: $pass passed, $fail failed"
[[ $fail -eq 0 ]]
