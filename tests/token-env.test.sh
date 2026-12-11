#!/usr/bin/env bash
# Tests for OPS-244: app-token.sh starts from a fixed PATH and a scrubbed environment (no GH_*,
# proxy or CA-bundle variables that could redirect gh or curl) unless FACTORY_TESTING=1. The scripts are sourced
# with bad arguments so they exit 2 right after the prelude; an EXIT trap dumps what the process then sees.
set -euo pipefail
unset BASH_ENV ENV FACTORY_TESTING; export -n PS4 2>/dev/null || true
here="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
t() { if "$@"; then pass=$((pass+1)); else echo "  FAIL: $*"; fail=$((fail+1)); fi; }
fixed="/usr/bin:/bin:/usr/sbin:/sbin:/usr/local/bin:/opt/homebrew/bin"
mkdir -p "$tmp/shim"
userhome="$(eval "printf %s ~$(id -un)")"   # the home folder in the user database (tilde expansion of ~user)
dirty=(GH_TOKEN=gh-secret GH_HOST=evil.test GH_ENTERPRISE_TOKEN=x GH_CONFIG_DIR=/evil GITHUB_TOKEN=g GITHUB_ENTERPRISE_TOKEN=g
       HTTPS_PROXY=http://evil.test https_proxy=http://evil.test HTTP_PROXY=http://evil.test http_proxy=http://evil.test
       ALL_PROXY=http://evil.test all_proxy=http://evil.test NO_PROXY=x no_proxy=x
       SSL_CERT_FILE=/evil SSL_CERT_DIR=/evil CURL_CA_BUNDLE=/evil REQUESTS_CA_BUNDLE=/evil CURL_HOME=/evil OPENSSL_CONF=/evil OPENSSL_MODULES=/evil SSLKEYLOGFILE=/evil
       XDG_CONFIG_HOME=/evil XDG_CONFIG_DIRS=/evil XDG_DATA_HOME=/evil XDG_CACHE_HOME=/evil XDG_STATE_HOME=/evil
       FACTORY_GH_OWNER=o FACTORY_CONFIG_DIR=/evil FACTORY_ROOT=/evil FACTORY_RUN_DIR=/evil)   # incl. the four test overrides (OPS-241)
names=(); for kv in "${dirty[@]}"; do names+=("${kv%%=*}"); done
# seen <script> [FACTORY_TESTING=1] : runs the script's prelude under a dirty env, writes the env it ends up with to $tmp/seen
seen() { local s="$1"; shift
  env -i HOME="$tmp" PATH="$tmp/shim:$fixed" "${dirty[@]}" FACTORY_KEEP=1 "$@" \
    bash -c 'trap "env > \"$0\"" EXIT; source "$1"' "$tmp/seen" "$here/scripts/$s" >/dev/null 2>&1 || true; }
s=app-token.sh   # the one script that scrubs the environment (a single case now: no loop)
{
  seen "$s"
  t [ -s "$tmp/seen" ]
  t [ "$(sed -n 's/^PATH=//p' "$tmp/seen")" = "$fixed" ]                      # the shim dir is gone, the fixed PATH is set
  for n in "${names[@]}"; do t bash -c '! grep -q "^$1=" "$2"' _ "$n" "$tmp/seen"; done   # every dirty name scrubbed
  t grep -q '^FACTORY_KEEP=1$' "$tmp/seen"                                    # unrelated variables stay
  t [ "$(sed -n 's/^HOME=//p' "$tmp/seen")" = "$userhome" ]                   # HOME comes from the user database, not the environment
  seen "$s" FACTORY_TESTING=1
  t [ "$(sed -n 's/^PATH=//p' "$tmp/seen")" = "$tmp/shim:$fixed" ]            # testing mode keeps the caller's PATH
  for n in "${names[@]}"; do t grep -q "^$n=" "$tmp/seen"; done               # ... and the whole environment
  t [ "$(sed -n 's/^HOME=//p' "$tmp/seen")" = "$tmp" ]                        # ... including HOME
}
# trust-check.sh's header must not claim more than it does: gh is found on PATH, so only git and jq are neutralised
t bash -c '! grep -q "PATH shim, GIT_" "$1"' _ "$here/scripts/trust-check.sh"
t grep -q 'neutralised for git and jq' "$here/scripts/trust-check.sh"
echo "token-env: $pass passed, $fail failed"; [ "$fail" -eq 0 ]
