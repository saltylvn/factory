#!/usr/bin/env bash
# Tests for scripts/verify-actors.sh (OPS-182 part 1): every claim kind ok/mismatch in both IDENTITY_MODEs,
# malformed input, and fail-closed registry rows. Throwaway registry, no network. Phase 6 (the removal): the claims are
# GitHub's (reviews and merges, by user id); the old tracker's comment and history inputs are refused, not ignored.
set -euo pipefail
unset BASH_ENV ENV; export -n PS4 2>/dev/null || true
here="$(cd "$(dirname "$0")/.." && pwd)"
export FACTORY_TESTING=1
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
t() { if "$@"; then pass=$((pass+1)); else echo "  FAIL: $*"; fail=$((fail+1)); fi; }
va="$here/scripts/verify-actors.sh"

# registry: the shipped one with the id columns (2-4) of some roles filled in
root="$tmp/root"; mkdir -p "$root/ops"; export FACTORY_ROOT="$root"
mkreg() { # role=login,ghid,appid ... -> $root/ops/identities.tsv
  awk -F'\t' -v OFS='\t' -v spec="$(IFS=';'; echo "$*")" '
    BEGIN { n = split(spec, s, ";"); for (i = 1; i <= n; i++) { split(s[i], kv, "="); split(kv[2], f, ","); m[kv[1]] = f[1] "\t" f[2] "\t" f[3] } }
    /^#/ || $0 == "" { print; next }
    $1 in m { split(m[$1], f, "\t"); $2 = f[1]; $3 = f[2]; $4 = f[3] }
    { print }' "$here/ops/identities.tsv" > "$root/ops/identities.tsv"
}
full_reg() {
  mkreg "commander=tyler,5,-" "sentinel=sentinel-bot,111,222" "planner=planner-bot,121,122" "overwatch=ow-bot,131,132" "merger=merge-bot[bot],141,142" "breacher=breach-bot,151,152"
}
full_reg

# run <mode> <json> : sets $out (stdout) and $rc
run() { set +e; out="$(printf '%s' "$2" | IDENTITY_MODE="$1" bash "$va" 2>"$tmp/err")"; rc=$?; set -e; }
has() { grep -qx "$1" <<<"$out"; }
doc() { # <github-claim-json> -> full input for ticket OPS-9
  jq -nc --argjson o "$1" '{ticket:"OPS-9", github:[$o]}'
}

# ---- GitHub merge (merger) and review (Sentinel round); the id wins over a spoofed login
gh() { jq -nc --arg k "$1" --arg b "$2" --arg l "$3" --argjson i "$4" '{kind:$k, body:$b, login:$l, id:$i, createdAt:"2026-12-09T10:00:00Z"}'; }
run strict "$(doc "$(gh merge "" "merge-bot[bot]" 141)")"; t has "IDENTITY=ok CLAIM=merge TICKET=OPS-9"
run legacy "$(doc "$(gh merge "" "merge-bot[bot]" 141)")"; t has "IDENTITY=ok CLAIM=merge TICKET=OPS-9"
run strict "$(doc "$(gh merge "" "tyler" 5)")"; t has "IDENTITY=mismatch CLAIM=merge TICKET=OPS-9"; t [ "$rc" -eq 1 ]
run legacy "$(doc "$(gh merge "" "tyler" 5)")"; t has "IDENTITY=warn CLAIM=merge TICKET=OPS-9"; t [ "$rc" -eq 0 ]
run strict "$(doc "$(gh merge "" "merge-bot[bot]" 999)")"; t has "IDENTITY=mismatch CLAIM=merge TICKET=OPS-9"
# Sentinel finding (round 1): an App id is not a user id. An outsider whose GitHub user id equals a role's App id
# (222 = sentinel App, 142 = merger App in this fixture) must not pass as that role, even with the role's login.
run strict "$(doc "$(gh review "[Sentinel] Round 2/3 APPROVE" "outsider" 222)")"; t has "IDENTITY=mismatch CLAIM=sentinel-round TICKET=OPS-9"; t [ "$rc" -eq 1 ]
run strict "$(doc "$(gh review "[Sentinel] Round 2/3 APPROVE" "sentinel-bot" 222)")"; t has "IDENTITY=mismatch CLAIM=sentinel-round TICKET=OPS-9"
run strict "$(doc "$(gh merge "" "outsider" 142)")"; t has "IDENTITY=mismatch CLAIM=merge TICKET=OPS-9"; t [ "$rc" -eq 1 ]
run legacy "$(doc "$(gh merge "" "outsider" 142)")"; t has "IDENTITY=warn CLAIM=merge TICKET=OPS-9"
run strict "$(doc "$(gh review "[Sentinel] Round 2/3 APPROVE" "sentinel-bot" 111)")"; t has "IDENTITY=ok CLAIM=sentinel-round TICKET=OPS-9"
run legacy "$(doc "$(gh review "[Sentinel] Round 2/3 APPROVE" "sentinel-bot" 111)")"; t has "IDENTITY=ok CLAIM=sentinel-round TICKET=OPS-9"
run strict "$(doc "$(gh review "[Sentinel] Round 2/3 APPROVE" "planner-bot" 121)")"; t has "IDENTITY=mismatch CLAIM=sentinel-round TICKET=OPS-9"
run legacy "$(doc "$(gh review "[Sentinel] Round 2/3 APPROVE" "planner-bot" 121)")"; t has "IDENTITY=warn CLAIM=sentinel-round TICKET=OPS-9"
run strict "$(doc "$(gh review "looks fine" "anyone" 9)")"; t [ -z "$out" ]; t [ "$rc" -eq 0 ]
# A claim by login alone (the id is null) is matched by login; a login that is not in the registry never passes.
run strict "$(doc "$(gh review "[Sentinel] Round 1/3 OK" "sentinel-bot" null)")"; t has "IDENTITY=ok CLAIM=sentinel-round TICKET=OPS-9"
run strict "$(doc "$(gh review "[Sentinel] Round 1/3 OK" "someone-else" null)")"; t has "IDENTITY=mismatch CLAIM=sentinel-round TICKET=OPS-9"

# ---- mode handling: unset, empty and unknown modes fail closed as strict
d="$(doc "$(gh review "[Sentinel] Round 1/3 CHANGES" "planner-bot" 121)")"
set +e; out="$(printf '%s' "$d" | env -u IDENTITY_MODE bash "$va" 2>/dev/null)"; rc=$?; set -e
t has "IDENTITY=mismatch CLAIM=sentinel-round TICKET=OPS-9"; t [ "$rc" -eq 1 ]
run bogus "$d"; t has "IDENTITY=mismatch CLAIM=sentinel-round TICKET=OPS-9"; t [ "$rc" -eq 1 ]
run "" "$d"; t has "IDENTITY=mismatch CLAIM=sentinel-round TICKET=OPS-9"

# ---- several claims: one line each, in input order
multi="$(jq -nc --argjson a "$(gh review "[Sentinel] Round 1/3 OK" "sentinel-bot" 111)" --argjson b "$(gh merge "" "planner-bot" 121)" '{ticket:"OPS-9", github:[$a,$b]}')"
run legacy "$multi"; t [ "$(wc -l <<<"$out" | tr -d ' ')" -eq 2 ]
t [ "$(sed -n 1p <<<"$out")" = "IDENTITY=ok CLAIM=sentinel-round TICKET=OPS-9" ]
t [ "$(sed -n 2p <<<"$out")" = "IDENTITY=warn CLAIM=merge TICKET=OPS-9" ]
run strict "$multi"; t [ "$rc" -eq 1 ]; t [ "$(sed -n 2p <<<"$out")" = "IDENTITY=mismatch CLAIM=merge TICKET=OPS-9" ]
run strict '{"ticket":"OPS-9","github":[]}'; t [ -z "$out" ]; t [ "$rc" -eq 0 ]
run strict '{"ticket":"OPS-9"}'; t [ -z "$out" ]; t [ "$rc" -eq 0 ]

# ---- malformed input: exit 2, no output, never ok. The old tracker's inputs are refused, not ignored: a caller that
# still sends them must not read the silence as "verified".
for bad in '' 'not json' '[]' '{"github":[]}' '{"ticket":"bad id","github":[]}' '{"ticket":"OPS-9","github":"x"}' \
           '{"ticket":"OPS-9","github":[{"kind":"push","login":"a","id":1}]}' '{"ticket":"OPS-9","github":[{"kind":"merge"}]}' \
           '{"ticket":"OPS-9","comments":[]}' '{"ticket":"OPS-9","history":[]}' \
           '{"ticket":"OPS-9","comments":[{"body":"[Sentinel] Round 1/3 OK","userId":"u","botActorId":null,"createdAt":"2026-12-09T10:00:00Z"}],"github":[]}'; do
  for m in strict legacy; do run "$m" "$bad"; t [ "$rc" -eq 2 ]; t [ -z "$out" ]; done
done

# ---- fail closed on the registry: an empty ("-") id row never verifies; a missing or invalid registry stops with exit 3
mkreg "commander=tyler,5,-"   # sentinel row left at "-"
run strict "$(doc "$(gh review "[Sentinel] Round 1/3 OK" "sentinel-bot" 111)")"; t has "IDENTITY=mismatch CLAIM=sentinel-round TICKET=OPS-9"
run strict "$(doc "$(gh review "[Sentinel] Round 1/3 OK" "-" null)")"; t has "IDENTITY=mismatch CLAIM=sentinel-round TICKET=OPS-9"
run strict "$(doc "$(gh review "[Sentinel] Round 1/3 OK" "" null)")"; t has "IDENTITY=mismatch CLAIM=sentinel-round TICKET=OPS-9"
run legacy "$(doc "$(gh review "[Sentinel] Round 1/3 OK" "" null)")"; t has "IDENTITY=warn CLAIM=sentinel-round TICKET=OPS-9"
rm "$root/ops/identities.tsv"
run legacy "$(doc "$(gh review "[Sentinel] Round 1/3 OK" "sentinel-bot" 111)")"; t [ "$rc" -eq 3 ]; t [ -z "$out" ]
printf 'garbage\n' > "$root/ops/identities.tsv"
run legacy "$(doc "$(gh review "[Sentinel] Round 1/3 OK" "sentinel-bot" 111)")"; t [ "$rc" -eq 3 ]; t [ -z "$out" ]
# a registry that still has the old tracker's column (15 fields) is invalid, not read with shifted columns
awk -F'\t' -v OFS='\t' '/^#/ { print; next } { print $1, $2, $3, $4, "-", $5, $6, $7, $8, $9, $10, $11, $12, $13, $14 }' "$here/ops/identities.tsv" > "$root/ops/identities.tsv"
run strict "$(doc "$(gh review "[Sentinel] Round 1/3 OK" "factory-sentinel-agent[bot]" 367144694)")"; t [ "$rc" -eq 3 ]; t [ -z "$out" ]

echo "verify-actors: $pass passed, $fail failed"
[[ $fail -eq 0 ]]
