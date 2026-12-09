#!/usr/bin/env bash
# Tests for ops/identities.tsv, scripts/identity.sh, scripts/app-token.sh and scripts/linear-token.sh (OPS-176).
# Fake keys, stub curl/openssl, throwaway factory root: no network, no real secrets.
set -euo pipefail
unset BASH_ENV ENV; export -n PS4 2>/dev/null || true
here="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
t() { if "$@"; then pass=$((pass+1)); else echo "  FAIL: $*"; fail=$((fail+1)); fi; }
code_of() { set +e; "$@" >/dev/null 2>&1; local c=$?; set -e; echo "$c"; }
TAB=$'\t'

# ---- registry file shipped in the repo
export FACTORY_ROOT="$here"
t [ "$(code_of bash "$here/scripts/identity.sh" validate)" -eq 0 ]
for r in commander breacher sentinel merger overwatch planner recon; do
  t [ "$(bash "$here/scripts/identity.sh" get "$r" github_app_id)" = "-" ]   # empty until the setup ticket
done
t grep -qx 'ops/identities.tsv' "$here/ops/risky-paths.txt"
for f in scripts/identity.sh scripts/app-token.sh scripts/linear-token.sh; do t grep -qx "$f" "$here/ops/risky-paths.txt"; done

# ---- identity.sh against fixture registries
root="$tmp/root"; mkdir -p "$root/ops"; export FACTORY_ROOT="$root"
idf="$root/ops/identities.tsv"; id="$here/scripts/identity.sh"
rows() { # [role=value...] : good registry; "role=row" replaces a role's row, "drop=role" removes it
  local r line
  for r in commander breacher sentinel merger overwatch planner recon; do
    line="$r${TAB}-${TAB}-${TAB}-${TAB}-"
    for o in "$@"; do [[ "$o" == "$r="* ]] && line="$r${TAB}${o#*=}"; [[ "$o" == "drop=$r" ]] && line=""; done
    [ -z "$line" ] || printf '%s\n' "$line"
  done
}
{ echo "# header"; rows "sentinel=sentinel-bot${TAB}111${TAB}222${TAB}lin-abc" "commander=tyler${TAB}5${TAB}-${TAB}-"; } > "$idf"
t [ "$(code_of bash "$id" validate)" -eq 0 ]
t [ "$(bash "$id" get sentinel github_login)" = "sentinel-bot" ]
t [ "$(bash "$id" get sentinel github_app_id)" = "222" ]
t [ "$(bash "$id" role-of github 111)" = "sentinel" ]
t [ "$(bash "$id" role-of github sentinel-bot)" = "sentinel" ]
t [ "$(bash "$id" role-of github-app 222)" = "sentinel" ]
t [ "$(bash "$id" role-of linear lin-abc)" = "sentinel" ]
t [ "$(code_of bash "$id" role-of github 999)" -eq 1 ]          # unknown actor
t [ "$(code_of bash "$id" role-of github -)" -eq 1 ]            # "-" is never an identity
t [ "$(code_of bash "$id" get nobody github_login)" -eq 1 ]
t [ "$(code_of bash "$id" get sentinel nofield)" -eq 2 ]
t [ "$(code_of bash "$id" role-of badsystem 1)" -eq 2 ]
t [ "$(code_of bash "$id" frobnicate)" -eq 2 ]
bad() { # <label> <registry rows...> : validate, get and role-of all fail closed (3)
  { echo "# header"; "$@"; } > "$idf"
  t [ "$(code_of bash "$id" validate)" -eq 3 ]
  t [ "$(code_of bash "$id" get commander github_login)" -eq 3 ]
  t [ "$(code_of bash "$id" role-of github 5)" -eq 3 ]
}
bad rows "drop=recon"                                           # missing role
bad rows "planner=a${TAB}b"                                     # too few columns
bad rows "planner=-${TAB}-${TAB}-${TAB}-${TAB}-"                # too many columns
bad rows "planner=bad login${TAB}-${TAB}-${TAB}-"               # malformed login
bad rows "planner=-${TAB}12x${TAB}-${TAB}-"                     # malformed user id
bad rows "planner=-${TAB}-${TAB}-${TAB}bad id!"                 # malformed linear id
bad rows "planner=dup${TAB}7${TAB}-${TAB}-" "recon=dup2${TAB}7${TAB}-${TAB}-"   # same user id on two roles
bad bash -c "$(declare -f rows); TAB=\$'\\t'; rows; printf 'recon\t-\t-\t-\t-\n'"  # duplicate role row
bad bash -c "printf 'ghost\t-\t-\t-\t-\n'"                      # unknown role
rm -f "$idf"; t [ "$(code_of bash "$id" validate)" -eq 3 ]      # missing file
: > "$idf"; t [ "$(code_of bash "$id" validate)" -eq 3 ]        # empty file

# ---- app-token.sh: stub openssl/curl, fake config, allowed callers only
export FACTORY_ROOT="$tmp/fr"; fr="$FACTORY_ROOT"
mkdir -p "$fr/scripts" "$fr/ops" "$fr/skills/breach/scripts" "$fr/skills/sentinel/scripts" "$fr/skills/dispatch/scripts" "$tmp/bin" "$tmp/cfg"
cp "$here/scripts/app-token.sh" "$here/scripts/identity.sh" "$here/scripts/linear-token.sh" "$fr/scripts/"
cp "$here/ops/identities.tsv" "$fr/ops/"
TOKEN="tok-ROLE-0123456789"; export TOKEN
cat > "$tmp/bin/openssl" <<'EOF'
#!/usr/bin/env bash
case "$1" in base64) base64 | tr -d '\n' ;; dgst) cat >/dev/null; printf 'sig' ;; *) exit 1 ;; esac
EOF
cat > "$tmp/bin/curl" <<'EOF'
#!/usr/bin/env bash
{ printf '%s\n' "$@"; cat; } > "$FACTORY_ROOT/curl.log"
[ -z "${STUB_API_FAIL:-}" ] || exit 22
printf '{"access_token":"%s","token":"%s","expires_in":86400}' "$TOKEN" "$TOKEN"
EOF
chmod +x "$tmp/bin/"*
cfg="$tmp/cfg"
printf 'FACTORY_APP_ID=11\nFACTORY_APP_INSTALLATION_ID=22\n' > "$cfg/app.env"; echo "fake key" > "$cfg/agent-app.pem"
printf 'FACTORY_APP_ID=33\nFACTORY_APP_INSTALLATION_ID=44\n' > "$cfg/app-sentinel.env"; echo "fake key" > "$cfg/app-sentinel.pem"
printf 'FACTORY_APP_ID=55\nFACTORY_APP_INSTALLATION_ID=66\n' > "$cfg/app-merger.env"; echo "fake key" > "$cfg/app-merger.pem"
# Allowed callers: a minimal script at the allowed path that prints the minted token.
caller() { # <relpath> : makes $fr/<relpath> call app-token.sh with its own args
  printf '#!/usr/bin/env bash\nt="$(bash "%s/scripts/app-token.sh" "$@")" || exit $?\nprintf "%%s\\n" "$t"\n' "$fr" > "$fr/$1"
}
for p in skills/breach/scripts/breach-push.sh skills/breach/scripts/breach-pr.sh skills/sentinel/scripts/review.sh skills/dispatch/scripts/merge-gate.sh skills/dispatch/scripts/other.sh skills/breach/scripts/review.sh; do caller "$p"; done
run() { FACTORY_CONFIG_DIR="$cfg" PATH="$tmp/bin:$PATH" bash "$@"; }
mint() { rm -f "$fr/curl.log"; set +e; run "$@" >"$tmp/out" 2>"$tmp/err"; mrc=$?; set -e; }

mint "$fr/skills/breach/scripts/breach-pr.sh" breacher o/factory
t [ "$mrc" -eq 0 ]; t [ "$(cat "$tmp/out")" = "$TOKEN" ]; t [ ! -s "$tmp/err" ]
t grep -qF '{"repositories":["factory"],"permissions":{"contents":"write","pull_requests":"write"}}' "$fr/curl.log"
t grep -q '/app/installations/22/access_tokens$' "$fr/curl.log"
t grep -q '^Authorization: Bearer [A-Za-z0-9_-]*\.[A-Za-z0-9_-]*\.c2ln$' "$fr/curl.log"
mint "$fr/skills/breach/scripts/breach-push.sh" breacher o/factory; t [ "$mrc" -eq 0 ]
mint "$fr/skills/sentinel/scripts/review.sh" sentinel o/factory
t [ "$mrc" -eq 0 ]; t grep -q '/app/installations/44/access_tokens$' "$fr/curl.log"
t grep -qF '"permissions":{"contents":"read","pull_requests":"write"}' "$fr/curl.log"      # least privilege for the reviewer
mint "$fr/skills/dispatch/scripts/merge-gate.sh" merger o/factory
t [ "$mrc" -eq 0 ]; t grep -q '/app/installations/66/access_tokens$' "$fr/curl.log"

# wrong caller or wrong role/caller pair: exit 10, curl never runs, no token anywhere
refused() { # <expected rc> <args...>
  local want="$1"; shift; mint "$@"
  t [ "$mrc" -eq "$want" ]; t [ ! -e "$fr/curl.log" ]
  t bash -c '! grep -q "$TOKEN" "$1" "$2"' _ "$tmp/out" "$tmp/err"
}
refused 10 "$fr/scripts/app-token.sh" breacher o/factory                              # direct
refused 10 "$fr/skills/dispatch/scripts/other.sh" merger o/factory                    # right role, not allowlisted script
refused 10 "$fr/skills/breach/scripts/review.sh" sentinel o/factory                   # sentinel script name in the wrong folder
refused 10 "$fr/skills/breach/scripts/breach-pr.sh" merger o/factory                  # breacher's script, merger's role
refused 10 "$fr/skills/sentinel/scripts/review.sh" breacher o/factory                 # sentinel's script, breacher's role
refused 10 "$fr/skills/dispatch/scripts/merge-gate.sh" sentinel o/factory
refused 2 "$fr/skills/breach/scripts/breach-pr.sh" planner o/factory                  # role with no App token
refused 2 "$fr/skills/breach/scripts/breach-pr.sh" breacher no-slash
refused 2 "$fr/skills/breach/scripts/breach-pr.sh" breacher
env_denied() { rm -f "$fr/curl.log"; set +e; FACTORY_CONFIG_DIR="$cfg" PATH="$tmp/bin:$PATH" "$@" >"$tmp/out" 2>/dev/null; mrc=$?; set -e
  t [ "$mrc" -eq 10 ]; t [ ! -e "$fr/curl.log" ]; }
env_denied env LD_PRELOAD=/nonexistent/x.so bash "$fr/skills/breach/scripts/breach-pr.sh" breacher o/factory
env_denied env SHELLOPTS=xtrace bash "$fr/skills/breach/scripts/breach-pr.sh" breacher o/factory

# fail closed with exit 8: missing key/config, API error; never prints the key, token never in stderr
rm -f "$cfg/app-sentinel.pem"; mint "$fr/skills/sentinel/scripts/review.sh" sentinel o/factory
t [ "$mrc" -eq 8 ]; t [ ! -e "$fr/curl.log" ]; t grep -q 'private key missing' "$tmp/err"
echo "fake key" > "$cfg/app-sentinel.pem"
rm -f "$cfg/app-merger.env"; mint "$fr/skills/dispatch/scripts/merge-gate.sh" merger o/factory; t [ "$mrc" -eq 8 ]
STUB_API_FAIL=1 mint "$fr/skills/breach/scripts/breach-pr.sh" breacher o/factory; t [ "$mrc" -eq 8 ]
t bash -c '! grep -q "fake key" "$1" "$2"' _ "$tmp/out" "$tmp/err"

# agent-token.sh stays as a thin wrapper for breacher (only breach-push/pr allowed)
cp "$here/skills/breach/scripts/agent-token.sh" "$fr/skills/breach/scripts/"
printf '#!/usr/bin/env bash\nt="$(bash "%s/skills/breach/scripts/agent-token.sh" "$@")" || exit $?\nprintf "%%s\\n" "$t"\n' "$fr" > "$fr/skills/breach/scripts/breach-pr.sh"
mint "$fr/skills/breach/scripts/breach-pr.sh" o/factory
t [ "$mrc" -eq 0 ]; t [ "$(cat "$tmp/out")" = "$TOKEN" ]
t grep -q '/app/installations/22/access_tokens$' "$fr/curl.log"
t [ "$(wc -l < "$here/skills/breach/scripts/agent-token.sh")" -le 12 ]

# ---- linear-token.sh
lt="$fr/scripts/linear-token.sh"; rundir="$tmp/run"
printf 'LINEAR_CLIENT_ID=cid\nLINEAR_CLIENT_SECRET=SECRET-xyz-987\n' > "$cfg/linear-sentinel.env"
lin() { FACTORY_CONFIG_DIR="$cfg" FACTORY_RUN_DIR="$rundir" PATH="$tmp/bin:$PATH" bash "$lt" "$@"; }
lmint() { rm -f "$fr/curl.log"; set +e; lin "$@" >"$tmp/out" 2>"$tmp/err"; mrc=$?; set -e; }
lmint sentinel
t [ "$mrc" -eq 0 ]
t [ "$(jq -c . "$tmp/out")" = "{\"Authorization\":\"Bearer $TOKEN\"}" ]            # only the headers JSON
t [ "$(jq -r 'keys | length' "$tmp/out")" -eq 1 ]
t [ ! -s "$tmp/err" ]
t grep -q 'api.linear.app/oauth/token' "$fr/curl.log"
t grep -q 'grant_type=client_credentials' "$fr/curl.log"
t bash -c '! grep -q "SECRET-xyz-987" "$1"' _ "$tmp/err"
t [ "$(ls -l "$rundir/linear-sentinel.token" | cut -c1-10)" = "-rw-------" ]       # cached mode 600
lmint sentinel; t [ "$mrc" -eq 0 ]; t [ ! -e "$fr/curl.log" ]                       # second call uses the cache, no API
touch -t 200001010000 "$rundir/linear-sentinel.token"                               # stale cache is not trusted
lmint sentinel; t [ -e "$fr/curl.log" ]; t [ "$mrc" -eq 0 ]
lmint sentinel --revoke
t [ "$mrc" -eq 0 ]; t [ ! -e "$rundir/linear-sentinel.token" ]; t grep -q 'oauth/revoke' "$fr/curl.log"
t [ ! -s "$tmp/out" ]; t bash -c '! grep -q "$TOKEN" "$1"' _ "$tmp/err"
lmint sentinel --revoke; t [ "$mrc" -eq 0 ]; t [ ! -e "$fr/curl.log" ]              # nothing cached: no-op
lmint nobody; t [ "$mrc" -eq 2 ]                                                     # not in the registry
lmint planner; t [ "$mrc" -eq 8 ]; t grep -q 'config missing' "$tmp/err"             # no linear-planner.env
STUB_API_FAIL=1 lmint sentinel; t [ "$mrc" -eq 8 ]; t [ ! -e "$rundir/linear-sentinel.token" ]
t bash -c '! grep -q "SECRET-xyz-987" "$1" "$2"' _ "$tmp/out" "$tmp/err"
lmint 'bad/role'; t [ "$mrc" -eq 2 ]
echo "identities: $pass passed, $fail failed"; [ "$fail" -eq 0 ]
