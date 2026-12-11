#!/usr/bin/env bash
# Tests for ops/identities.tsv, scripts/identity.sh, scripts/app-token.sh and scripts/linear-token.sh (OPS-176).
# Fake keys, stub curl/openssl, throwaway factory root: no network, no real secrets.
set -euo pipefail
unset BASH_ENV ENV; export -n PS4 2>/dev/null || true
here="$(cd "$(dirname "$0")/.." && pwd)"; export here
export FACTORY_TESTING=1   # the token scripts honour FACTORY_* overrides only under this flag (OPS-241)
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
t() { if "$@"; then pass=$((pass+1)); else echo "  FAIL: $*"; fail=$((fail+1)); fi; }
code_of() { set +e; "$@" >/dev/null 2>&1; local c=$?; set -e; echo "$c"; }
TAB=$'\t'

# ---- registry file shipped in the repo
export FACTORY_ROOT="$here"
t [ "$(code_of bash "$here/scripts/identity.sh" validate)" -eq 0 ]
for r in commander overwatch planner recon; do
  t [ "$(bash "$here/scripts/identity.sh" get "$r" github_app_id)" = "-" ]   # no GitHub App for these roles
done
# The three GitHub Apps (SLTY-175): ids the Commander's apps were issued (Apps' own ids; bot user ids are public).
t [ "$(bash "$here/scripts/identity.sh" get breacher github_app_id)" = "6107122" ]
t [ "$(bash "$here/scripts/identity.sh" get sentinel github_app_id)" = "6141034" ]
t [ "$(bash "$here/scripts/identity.sh" get merger github_app_id)" = "6141088" ]
t [ "$(bash "$here/scripts/identity.sh" get breacher github_login)" = "factory-builder-agent[bot]" ]
t [ "$(bash "$here/scripts/identity.sh" get sentinel github_login)" = "factory-sentinel-agent[bot]" ]
t [ "$(bash "$here/scripts/identity.sh" get merger github_login)" = "factory-merger-agent[bot]" ]
t [ "$(bash "$here/scripts/identity.sh" get breacher github_user_id)" = "366234702" ]
t [ "$(bash "$here/scripts/identity.sh" get sentinel github_user_id)" = "367144694" ]
t [ "$(bash "$here/scripts/identity.sh" get merger github_user_id)" = "367145658" ]
# The Dispatcher App (queue writer): its ids resolve to role dispatch and to no other role.
t [ "$(bash "$here/scripts/identity.sh" get dispatch github_app_id)" = "6161954" ]
t [ "$(bash "$here/scripts/identity.sh" get dispatch github_login)" = "factory-dispatcher-agent[bot]" ]
t [ "$(bash "$here/scripts/identity.sh" get dispatch github_user_id)" = "367673249" ]
t [ "$(bash "$here/scripts/identity.sh" role-of github 367673249)" = "dispatch" ]
t [ "$(bash "$here/scripts/identity.sh" role-of github 'factory-dispatcher-agent[bot]')" = "dispatch" ]
t [ "$(bash "$here/scripts/identity.sh" role-of github-app 6161954)" = "dispatch" ]
t grep -qx 'ops/identities.tsv' "$here/ops/risky-paths.txt"
for f in scripts/identity.sh scripts/app-token.sh scripts/linear-token.sh; do t grep -qx "$f" "$here/ops/risky-paths.txt"; done

# ---- identity.sh against fixture registries
root="$tmp/root"; mkdir -p "$root/ops"; export FACTORY_ROOT="$root"
idf="$root/ops/identities.tsv"; id="$here/scripts/identity.sh"
rows() { # [role=value...] : good registry; "role=row" replaces a role's row, "drop=role" removes it
  local r line
  for r in commander breacher sentinel merger overwatch planner recon build-team review-team complete dispatch; do
    line="$r${TAB}-${TAB}-${TAB}-${TAB}-"
    for o in "$@"; do [[ "$o" == "$r="* ]] && line="$r${TAB}${o#*=}"; [[ "$o" == "drop=$r" ]] && line=""; done
    # the OPS-196 columns (6-15) come from the shipped registry, so a row differs only in the OPS-176 columns under test
    [ -z "$line" ] || printf '%s\t%s\n' "$line" "$(awk -F'\t' -v r="$r" '$1 == r && !/^#/ { for (i = 6; i <= 15; i++) printf "%s%s", (i > 6 ? "\t" : ""), $i }' "$here/ops/identities.tsv")"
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
# Sentinel round 1: one parser for validate/get/role-of. A raw row replaces <drop...> roles; every command must exit 3.
rawbad() { # <printf format of the bad row> <roles to drop...>
  local fmt="$1"; shift; local d=() r
  for r in "$@"; do d+=("drop=$r"); done
  { echo "# header"; rows "${d[@]}"; printf "$fmt\n"; } > "$idf"
  t [ "$(code_of bash "$id" validate)" -eq 3 ]
  t [ "$(code_of bash "$id" get commander github_login)" -eq 3 ]
  t [ "$(code_of bash "$id" get planner github_app_id)" -eq 3 ]    # never a shifted column
  t [ "$(code_of bash "$id" role-of github-app 111)" -eq 3 ]
  t [ "$(code_of bash "$id" role-of github 111)" -eq 3 ]
}
rawbad 'planner\t\t-\t-\t-\t-' planner                           # double tab (6 columns, empty second)
rawbad 'sentinel\t\tbot\t111\t222\tlin' sentinel                 # the reviewer's exact example
rawbad 'planner\t-\t\t-\t-' planner                              # empty middle field, 5 columns
rawbad '\tplanner\t-\t-\t-\t-' planner                           # leading tab
rawbad 'planner\t-\t-\t-\t-\t' planner                           # trailing tab
rawbad 'planner\t-\t-\t-\t-\r' planner                           # CRLF
rawbad 'sentinel merger\t-\t-\t-\t-' sentinel merger             # multi-word role must not count as two
rawbad 'planner \t-\t-\t-\t-' planner                            # space in a field
rawbad 'planner\t-\t-\t-' planner                                # missing column
rawbad 'planner\t-\t-\t-\t-\t-' planner                          # extra column
rawbad 'recon\t-\t-\t-\t-' planner                               # duplicate role (recon twice, planner missing)
{ echo "# h"; rows; printf 'recon\t-\t-\t-\t-\n'; } > "$idf"; t [ "$(code_of bash "$id" validate)" -eq 3 ]   # duplicate role
rm -f "$idf"; t [ "$(code_of bash "$id" validate)" -eq 3 ]      # missing file
: > "$idf"; t [ "$(code_of bash "$id" validate)" -eq 3 ]        # empty file

# ---- app-token.sh: stub openssl/curl, fake config, allowed callers only
export FACTORY_ROOT="$tmp/fr"; fr="$FACTORY_ROOT"
mkdir -p "$fr/scripts" "$fr/ops" "$fr/skills/breach/scripts" "$fr/skills/sentinel/scripts" "$fr/skills/dispatch/scripts" "$tmp/bin" "$tmp/cfg"
cp "$here/scripts/app-token.sh" "$here/scripts/identity.sh" "$here/scripts/linear-token.sh" "$fr/scripts/"
cp "$here/scripts/trust-check.sh" "$fr/scripts/"   # OPS-236: the helper; the stub answers from $fr (FACTORY_ROOT)
cp "$here/ops/identities.tsv" "$fr/ops/"
TOKEN="tok-ROLE-0123456789"; export TOKEN
cat > "$tmp/bin/openssl" <<'EOF'
#!/usr/bin/env bash
case "$1" in base64) base64 | tr -d '\n' ;; dgst) cat >/dev/null; printf 'sig' ;; *) exit 1 ;; esac
EOF
cat > "$tmp/bin/curl" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$@" > "$FACTORY_ROOT/curl.argv"
{ cat "$FACTORY_ROOT/curl.argv"; cat; } > "$FACTORY_ROOT/curl.log"
[ -z "${STUB_API_FAIL:-}" ] || exit 22
printf '{"access_token":"%s","token":"%s","expires_in":86400}' "$TOKEN" "$TOKEN"
EOF
# jq stub: logs every argv, then runs the real jq (a credential in argv would show up in the process list)
real_jq="$(command -v jq)"
printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$@" >> "%s/jq.argv"\nexec "%s" "$@"\n' "$tmp" "$real_jq" > "$tmp/bin/jq"
chmod +x "$tmp/bin/"*
cp "$here/tests/fixtures/gh-trust.sh" "$tmp/bin/gh"; chmod +x "$tmp/bin/gh"   # OPS-236
export FACTORY_GH_OWNER=o
cfg="$tmp/cfg"
printf 'FACTORY_APP_ID=11\nFACTORY_APP_INSTALLATION_ID=22\n' > "$cfg/app.env"; echo "fake key" > "$cfg/agent-app.pem"
printf 'FACTORY_APP_ID=33\nFACTORY_APP_INSTALLATION_ID=44\n' > "$cfg/app-sentinel.env"; echo "fake key" > "$cfg/app-sentinel.pem"
printf 'FACTORY_APP_ID=55\nFACTORY_APP_INSTALLATION_ID=66\n' > "$cfg/app-merger.env"; echo "fake key" > "$cfg/app-merger.pem"
printf 'FACTORY_APP_ID=77\nFACTORY_APP_INSTALLATION_ID=88\n' > "$cfg/app-dispatch.env"; echo "fake key" > "$cfg/app-dispatch.pem"
chmod 600 "$cfg"/*
# Allowed callers: a minimal script at the allowed path that prints the minted token.
caller() { # <relpath> : makes $fr/<relpath> call app-token.sh with its own args
  printf '#!/usr/bin/env bash\nt="$(bash "%s/scripts/app-token.sh" "$@")" || exit $?\nprintf "%%s\\n" "$t"\n' "$fr" > "$fr/$1"
}
for p in skills/breach/scripts/breach-push.sh skills/breach/scripts/breach-pr.sh skills/sentinel/scripts/review.sh skills/dispatch/scripts/merge-gate.sh skills/dispatch/scripts/queue-github-write.sh skills/dispatch/scripts/other.sh skills/breach/scripts/review.sh; do caller "$p"; done
run() { FACTORY_CONFIG_DIR="$cfg" PATH="$tmp/bin:$PATH" bash "$@"; }
mint() { rm -f "$fr/curl.log"; set +e; run "$@" >"$tmp/out" 2>"$tmp/err"; mrc=$?; set -e; }

mint "$fr/skills/breach/scripts/breach-pr.sh" breacher o/factory
t [ "$mrc" -eq 0 ]; t [ "$(cat "$tmp/out")" = "$TOKEN" ]; t [ ! -s "$tmp/err" ]
t grep -qF '{"repositories":["factory"],"permissions":{"contents":"write","pull_requests":"write"}}' "$fr/curl.log"
t grep -q '/app/installations/22/access_tokens$' "$fr/curl.log"
t grep -q '^Authorization: Bearer [A-Za-z0-9_-]*\.[A-Za-z0-9_-]*\.c2ln$' "$fr/curl.log"
t [ "$(head -1 "$fr/curl.argv")" = -q ]                                                    # OPS-244: curl ignores any .curlrc
mint "$fr/skills/breach/scripts/breach-push.sh" breacher o/factory; t [ "$mrc" -eq 0 ]
mint "$fr/skills/sentinel/scripts/review.sh" sentinel o/factory
t [ "$mrc" -eq 0 ]; t grep -q '/app/installations/44/access_tokens$' "$fr/curl.log"
t grep -qF '"permissions":{"contents":"read","pull_requests":"write"}' "$fr/curl.log"      # least privilege for the reviewer
mint "$fr/skills/dispatch/scripts/merge-gate.sh" merger o/factory
t [ "$mrc" -eq 0 ]; t grep -q '/app/installations/66/access_tokens$' "$fr/curl.log"
mint "$fr/skills/dispatch/scripts/queue-github-write.sh" dispatch o/factory
t [ "$mrc" -eq 0 ]; t grep -q '/app/installations/88/access_tokens$' "$fr/curl.log"
t grep -qF '"permissions":{"issues":"write"}' "$fr/curl.log"                                  # least privilege for the queue writer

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
refused 10 "$fr/skills/dispatch/scripts/other.sh" dispatch o/factory                  # dispatch role, not the writer
refused 10 "$fr/skills/dispatch/scripts/merge-gate.sh" dispatch o/factory
refused 10 "$fr/skills/dispatch/scripts/queue-github-write.sh" merger o/factory       # the writer, another role
refused 10 "$fr/skills/dispatch/scripts/queue-github-write.sh" breacher o/factory
refused 2 "$fr/skills/breach/scripts/breach-pr.sh" planner o/factory                  # role with no App token
refused 2 "$fr/skills/breach/scripts/breach-pr.sh" breacher no-slash
refused 2 "$fr/skills/breach/scripts/breach-pr.sh" breacher other/factory              # owner is not the Factory's account
chmod 644 "$cfg/agent-app.pem"; refused 8 "$fr/skills/breach/scripts/breach-pr.sh" breacher o/factory   # key readable by others
t grep -q 'permissions' "$tmp/err"; chmod 600 "$cfg/agent-app.pem"
chmod 640 "$cfg/app.env"; refused 8 "$fr/skills/breach/scripts/breach-pr.sh" breacher o/factory; chmod 600 "$cfg/app.env"
refused 2 "$fr/skills/breach/scripts/breach-pr.sh" breacher
env_denied() { rm -f "$fr/curl.log"; set +e; FACTORY_CONFIG_DIR="$cfg" PATH="$tmp/bin:$PATH" "$@" >"$tmp/out" 2>/dev/null; mrc=$?; set -e
  t [ "$mrc" -eq 10 ]; t [ ! -e "$fr/curl.log" ]; }
env_denied env LD_PRELOAD=/nonexistent/x.so bash "$fr/skills/breach/scripts/breach-pr.sh" breacher o/factory
env_denied env SHELLOPTS=xtrace bash "$fr/skills/breach/scripts/breach-pr.sh" breacher o/factory

# fail closed with exit 8: missing key/config, API error; never prints the key, token never in stderr
rm -f "$cfg/app-sentinel.pem"; mint "$fr/skills/sentinel/scripts/review.sh" sentinel o/factory
t [ "$mrc" -eq 8 ]; t [ ! -e "$fr/curl.log" ]; t grep -q 'private key missing' "$tmp/err"
echo "fake key" > "$cfg/app-sentinel.pem"; chmod 600 "$cfg/app-sentinel.pem"
rm -f "$cfg/app-merger.env"; mint "$fr/skills/dispatch/scripts/merge-gate.sh" merger o/factory; t [ "$mrc" -eq 8 ]
rm -f "$cfg/app-dispatch.env"; mint "$fr/skills/dispatch/scripts/queue-github-write.sh" dispatch o/factory; t [ "$mrc" -eq 8 ]; t [ ! -e "$fr/curl.log" ]
printf 'FACTORY_APP_ID=77\nFACTORY_APP_INSTALLATION_ID=88\n' > "$cfg/app-dispatch.env"; chmod 600 "$cfg/app-dispatch.env"
STUB_API_FAIL=1 mint "$fr/skills/breach/scripts/breach-pr.sh" breacher o/factory; t [ "$mrc" -eq 8 ]
t bash -c '! grep -q "fake key" "$1" "$2"' _ "$tmp/out" "$tmp/err"

# OPS-108: FACTORY_APP_KEY forms. ~/, $HOME/ and ${HOME}/ resolve to HOME; a relative path to the config folder;
# nothing else is expanded. Errors name the resolved path (never the key contents); a missing key still exits 8.
home="$tmp/home"; mkdir -p "$home/keys" "$cfg/sub"
echo "fake key" > "$home/keys/k.pem"; echo "fake key" > "$cfg/sub/k.pem"; chmod 600 "$home/keys/k.pem" "$cfg/sub/k.pem"
cp "$cfg/app.env" "$tmp/app.env.orig"
keyform() { # <FACTORY_APP_KEY value> : rewrite breacher's app.env with that key path, then mint
  { cat "$tmp/app.env.orig"; printf 'FACTORY_APP_KEY=%s\n' "$1"; } > "$cfg/app.env"; chmod 600 "$cfg/app.env"
  rm -f "$fr/curl.log"; set +e; HOME="$home" run "$fr/skills/breach/scripts/breach-pr.sh" breacher o/factory >"$tmp/out" 2>"$tmp/err"; mrc=$?; set -e
}
# A literal ~/ is the config text under test.
# shellcheck disable=SC2088
tilde_form='~/keys/k.pem'
for form in "$tilde_form" '$HOME/keys/k.pem' '${HOME}/keys/k.pem' "$home/keys/k.pem" 'sub/k.pem' './sub/k.pem'; do
  keyform "$form"; t [ "$mrc" -eq 0 ]; t [ "$(cat "$tmp/out")" = "$TOKEN" ]
done
keyform '$HOME/keys/nope.pem'                                                         # truly missing: fails closed
t [ "$mrc" -eq 8 ]; t [ ! -e "$fr/curl.log" ]; t grep -qF "private key missing or unreadable: $home/keys/nope.pem" "$tmp/err"
keyform 'sub/nope.pem'; t [ "$mrc" -eq 8 ]; t grep -qF "unreadable: $cfg/sub/nope.pem" "$tmp/err"
keyform '$USER/keys/k.pem'; t [ "$mrc" -eq 8 ]; t grep -qF "unreadable: $cfg/\$USER/keys/k.pem" "$tmp/err"   # no other expansion
keyform '$(touch '"$tmp"'/pwned)/k.pem'; t [ "$mrc" -eq 8 ]; t [ ! -e "$tmp/pwned" ]                     # no eval
keyform '$HOMEkeys/k.pem'; t [ "$mrc" -eq 8 ]; t grep -qF "unreadable: $cfg/\$HOMEkeys/k.pem" "$tmp/err"   # only a whole $HOME/ prefix
chmod 644 "$home/keys/k.pem"; keyform "$tilde_form"
t [ "$mrc" -eq 8 ]; t grep -qF "permissions too open (chmod 600): $home/keys/k.pem" "$tmp/err"; chmod 600 "$home/keys/k.pem"
t bash -c '! grep -q "fake key" "$1" "$2"' _ "$tmp/out" "$tmp/err"
cp "$tmp/app.env.orig" "$cfg/app.env"; chmod 600 "$cfg/app.env"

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
printf 'LINEAR_CLIENT_ID=cid2\nLINEAR_CLIENT_SECRET=a&b+c%%d=\n' > "$cfg/linear-recon.env"
chmod 600 "$cfg"/linear-*.env; rm -f "$tmp/jq.argv"
lin() { FACTORY_CONFIG_DIR="$cfg" FACTORY_RUN_DIR="$rundir" PATH="$tmp/bin:$PATH" bash "$lt" "$@"; }
lmint() { rm -f "$fr/curl.log"; set +e; lin "$@" >"$tmp/out" 2>"$tmp/err"; mrc=$?; set -e; }
lmint sentinel
t [ "$mrc" -eq 0 ]
t [ "$(head -1 "$fr/curl.argv")" = -q ]                                           # OPS-244: curl ignores any .curlrc
t [ "$(jq -c . "$tmp/out")" = "{\"Authorization\":\"Bearer $TOKEN\"}" ]            # only the headers JSON
t [ "$(jq -r 'keys | length' "$tmp/out")" -eq 1 ]
t [ ! -s "$tmp/err" ]
t grep -q 'api.linear.app/oauth/token' "$fr/curl.log"
t grep -q 'grant_type=client_credentials' "$fr/curl.log"
t bash -c '! grep -q "SECRET-xyz-987" "$1"' _ "$tmp/err"
t [ -s "$tmp/jq.argv" ]; t bash -c '! grep -q "$TOKEN" "$1"' _ "$tmp/jq.argv"        # bearer token never in any jq argv
t bash -c '! grep -q "$TOKEN" "$1"' _ "$fr/curl.argv"                                # nor curl's
t bash -c '! grep -q "SECRET-xyz-987" "$1"' _ "$fr/curl.argv"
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
lmint recon; t [ "$mrc" -eq 0 ]
t grep -qF 'client_secret=a%26b%2Bc%25d%3D&' "$fr/curl.log"                           # form values are URL-encoded
lmint recon --revoke; t [ "$mrc" -eq 0 ]
mkdir -p "$rundir"; echo "decoy-$TOKEN" > "$tmp/decoy"; ln -s "$tmp/decoy" "$rundir/linear-recon.token"
lmint recon --revoke
t [ "$mrc" -eq 8 ]; t [ ! -e "$fr/curl.log" ]; t [ -f "$tmp/decoy" ]                  # symlinked cache: nothing sent, target kept
rm -f "$rundir/linear-recon.token"
chmod 644 "$cfg/linear-recon.env"; lmint recon; t [ "$mrc" -eq 8 ]; t [ ! -e "$fr/curl.log" ]; t grep -q 'permissions' "$tmp/err"
echo "identities: $pass passed, $fail failed"; [ "$fail" -eq 0 ]
