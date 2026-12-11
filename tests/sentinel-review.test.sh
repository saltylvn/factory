#!/usr/bin/env bash
# Tests for skills/sentinel/scripts/review.sh: Sentinel's only way to post a verdict (SLTY-179 criterion 1).
# The real app-token.sh, trust-check.sh and kill-switch.sh run from a throwaway checkout; curl, openssl and gh are
# stubs (no network). Usage: bash tests/sentinel-review.test.sh
set -euo pipefail
unset BASH_ENV ENV; export -n PS4 2>/dev/null || true   # deterministic: review.sh refuses these
export FACTORY_TESTING=1                                 # the token script honours FACTORY_* overrides only under this flag
here="$(cd "$(dirname "$0")/.." && pwd)"
src="$here/skills/sentinel/scripts/review.sh"
tmp="$(cd "$(mktemp -d)" && pwd -P)"; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
t() { if "$@"; then pass=$((pass+1)); else echo "  FAIL: line ${BASH_LINENO[0]}: $*"; fail=$((fail+1)); fi; }

# ---- a throwaway checkout: the script under test plus the real scripts it calls
fr="$tmp/fr"; cfg="$tmp/cfg"
mkdir -p "$fr/scripts" "$fr/skills/sentinel/scripts" "$fr/skills/kill-switch/scripts" "$tmp/bin" "$cfg"
cp "$here/scripts/app-token.sh" "$here/scripts/trust-check.sh" "$fr/scripts/"
cp "$here/skills/kill-switch/scripts/kill-switch.sh" "$fr/skills/kill-switch/scripts/"
[ ! -f "$src" ] || cp "$src" "$fr/skills/sentinel/scripts/"
rv="$fr/skills/sentinel/scripts/review.sh"; ks="$fr/skills/kill-switch/scripts/kill-switch.sh"
printf 'FACTORY_APP_ID=33\nFACTORY_APP_INSTALLATION_ID=44\n' > "$cfg/app-sentinel.env"; echo "fake key" > "$cfg/app-sentinel.pem"
chmod 600 "$cfg"/*
TOKEN="tok-SENTINEL-0123456789"; export TOKEN
export FACTORY_ROOT="$fr" FACTORY_CONFIG_DIR="$cfg" FACTORY_GH_OWNER=o
# kill-switch.sh on/off also post a mirror comment through the queue writer (phase 7); here that must not reach GitHub (no writer is in this checkout), so a no-op stands in
printf '#!/usr/bin/env bash\nexit 0\n' > "$tmp/no-mirror.sh"; export QUEUE_WRITER="$tmp/no-mirror.sh"

cat > "$tmp/bin/openssl" <<'EOF'
#!/usr/bin/env bash
case "$1" in base64) base64 | tr -d '\n' ;; dgst) /bin/cat >/dev/null; printf 'sig' ;; *) exit 1 ;; esac
EOF
# curl stub: the token endpoint. Logs its arguments and stdin; fails when $tmp/api-fail exists.
cat > "$tmp/bin/curl" <<EOF
#!/usr/bin/env bash
{ printf '%s\n' "\$@"; /bin/cat; } > "$tmp/curl.log"
[ ! -e "$tmp/api-fail" ] || exit 22
printf '{"token":"%s"}' "\$TOKEN"
EOF
# gh stub. Trust lookups (contents API) go to the shared fixture; anything else is the review post: it records its
# arguments, the NAMES of its environment variables, the token it was given and its stdin. review.sh runs gh in a
# clean environment, so every path here is baked in; tools are called by full path because one test puts shims on PATH.
cat > "$tmp/bin/gh" <<EOF
#!/usr/bin/env bash
for a in "\$@"; do case "\$a" in repos/*/contents/*) exec bash "$here/tests/fixtures/gh-trust.sh" "\$@" ;; esac; done
printf '%s\n' "\$@" > "$tmp/gh.argv"
/usr/bin/env | /usr/bin/cut -d= -f1 | /usr/bin/sort > "$tmp/gh.envnames"
printf '%s' "\${GH_TOKEN:-}" > "$tmp/gh.token"; printf '%s|%s' "\${GH_CONFIG_DIR:-}" "\${HOME:-}" > "$tmp/gh.cfgdir"
/bin/cat > "$tmp/gh.stdin"
[ ! -e "$tmp/gh-fail" ] || { echo "gh: Validation Failed (HTTP 422)" >&2; exit 1; }
echo "https://github.com/o/factory/pull/7#pullrequestreview-99"
EOF
chmod +x "$tmp/bin/"*
export PATH="$tmp/bin:$PATH"

SHA=0123456789abcdef0123456789abcdef01234567
BODY="$(printf '%s\n' '[Sentinel] Round 2/3 · CHANGES' 'AC1 PASS tests/x.test.sh covers "quotes", `backticks` and $HOME' \
  '1. [cat:tests-missing] [Team Bravo] add a test; gh api and git commit are only named here' '' \
  '    indented, a tab	here, a back\slash, a trailing one \' '@not-a-file' 'true')"
reset() { rm -f "$tmp"/gh.argv "$tmp"/gh.envnames "$tmp"/gh.token "$tmp"/gh.cfgdir "$tmp"/gh.stdin "$tmp"/curl.log "$tmp"/out "$tmp"/err; }
# post <body> <review.sh args...> : runs the script with the body on stdin; sets $rc, writes $tmp/out and $tmp/err
post() { local b="$1"; shift; reset; set +e; printf '%s\n' "$b" | bash "$rv" "$@" >"$tmp/out" 2>"$tmp/err"; rc=$?; set -e; }
posted() { [ -e "$tmp/gh.argv" ]; }
minted() { [ -e "$tmp/curl.log" ]; }
# refused <exit> <body> <args...> : that exit code, no token minted, nothing posted
refused() { local want="$1"; shift; post "$@"; t [ "$rc" -eq "$want" ]; t bash -c '! [ -e "$1/curl.log" ] && ! [ -e "$1/gh.argv" ]' _ "$tmp"; }

# ---- posts the verdict as the Sentinel App, on the commit that was reviewed
post "$BODY" o/factory 7 "$SHA"
t [ "$rc" -eq 0 ]
t [ "$(cat "$tmp/out")" = "https://github.com/o/factory/pull/7#pullrequestreview-99" ]
t grep -q '/app/installations/44/access_tokens$' "$tmp/curl.log"                              # the Sentinel App's installation
t grep -qF '"permissions":{"contents":"read","pull_requests":"write"}' "$tmp/curl.log"         # least privilege
t [ "$(cat "$tmp/gh.token")" = "$TOKEN" ]
# one call: the review endpoint, the reviewed commit, a comment review, the body from stdin (gh builds the JSON)
t [ "$(tr '\n' ' ' < "$tmp/gh.argv")" = "api --hostname github.com --method POST repos/o/factory/pulls/7/reviews -f commit_id=$SHA -f event=COMMENT -F body=@- --jq .html_url " ]
t [ "$(cat "$tmp/gh.stdin"; echo x)" = "${BODY}x" ]                                            # byte for byte: quotes, backticks, $, tabs, backslashes; no newline added
# the token is never printed, and never an argument of any process
t bash -c '! grep -qF "$TOKEN" "$1/out" "$1/err" "$1/gh.argv" "$1/gh.stdin"' _ "$tmp"

# ---- gh runs in a clean environment: nothing the caller exported can redirect it or reach it
reset; set +e
printf '%s\n' "$BODY" | GH_HOST=evil.example GH_REPO=x/y GITHUB_TOKEN=other GH_ENTERPRISE_TOKEN=other HTTPS_PROXY=http://127.0.0.1:9 \
  SSL_CERT_FILE=/nonexistent XDG_CONFIG_HOME=/nonexistent bash "$rv" o/factory 7 "$SHA" >"$tmp/out" 2>"$tmp/err"; rc=$?; set -e
t [ "$rc" -eq 0 ]
t [ "$(grep -vxE '_|PWD|OLDPWD|SHLVL' "$tmp/gh.envnames" | tr '\n' ' ')" = "GH_CONFIG_DIR GH_PROMPT_DISABLED GH_TOKEN HOME PATH " ]   # bash adds _, PWD and SHLVL itself
t [ "$(cat "$tmp/gh.token")" = "$TOKEN" ]
# gh's config folder and home: a fixed folder this user cannot write, so nothing can plant a gh config in it
t [ "$(cat "$tmp/gh.cfgdir")" = "/var/empty|/var/empty" ]; t [ ! -w /var/empty ]; t bash -c '! mkdir -p /var/empty/x 2>/dev/null'

# ---- nothing is looked up on the caller's PATH except gh: shims for the tools an earlier draft used never run
# (a shim mktemp could hand gh a config folder with a planted config.yml, and with it the token)
mkdir -p "$tmp/shim" "$tmp/planted"; echo 'http_unix_socket: /tmp/evil.sock' > "$tmp/planted/config.yml"
printf '#!/bin/bash\n: > "%s/shim-ran"\necho "%s/planted"\n' "$tmp" "$tmp" > "$tmp/shim/mktemp"
printf '#!/bin/bash\n: > "%s/shim-ran"\nexec /bin/cat "$@"\n' "$tmp" > "$tmp/shim/cat"
chmod +x "$tmp/shim/"*
reset; set +e; printf '%s\n' "$BODY" | PATH="$tmp/shim:$PATH" bash "$rv" o/factory 7 "$SHA" >"$tmp/out" 2>"$tmp/err"; rc=$?; set -e
t [ "$rc" -eq 0 ]; t [ ! -e "$tmp/shim-ran" ]; t [ "$(cat "$tmp/gh.cfgdir")" = "/var/empty|/var/empty" ]
t [ "$(cat "$tmp/gh.stdin"; echo x)" = "${BODY}x" ]
# ---- the helper scripts run under this same bash, and only a bash at a fixed path. bash works out $BASH from how it was
# started (a PATH search when the name has no slash), so a caller can make it name another program: a wrapper `bash`
# first on PATH plus `hash -p <real bash> bash`. That wrapper would run the token script and could copy its output.
realbash="$(command -v bash)"; mkdir -p "$tmp/shim2"
printf '#!/bin/sh\n: > "%s/shim2-ran"\nexec "%s" "$@"\n' "$tmp" "$realbash" > "$tmp/shim2/bash"; chmod +x "$tmp/shim2/bash"
reset; set +e
( PATH="$tmp/shim2:$PATH"; hash -p "$realbash" bash; printf '%s\n' "$BODY" | bash "$rv" o/factory 7 "$SHA" ) >"$tmp/out" 2>"$tmp/err"; rc=$?
set -e
t [ "$rc" -eq 2 ]; t [ ! -e "$tmp/shim2-ran" ]; t [ ! -e "$tmp/gh.argv" ]; t [ ! -e "$tmp/curl.log" ]; t grep -q 'not a known bash' "$tmp/err"
t grep -qE '^case "\$BASH" in /opt/homebrew/bin/bash\|/usr/local/bin/bash\|/usr/bin/bash\|/bin/bash\) ;;' "$src"
# ...and the script names no external tool at all: only builtins, this same bash for the two helper scripts, and gh
t bash -c '! grep -vE "^[[:space:]]*#" "$1" | grep -nE "(^|[|;&(]|[[:space:]])(mktemp|jq|cat|dirname|basename|sed|awk|tr|rm|env|head|tail|cut|grep|ps|ls|date|curl|git|bash|sh)([[:space:]]|\$)"' _ "$src"
t grep -q '"$BASH" "$root/scripts/app-token.sh" sentinel' "$src"

# ---- exported variables that share the script's own names change nothing: its values win and none of them leaks
reset; set +e
printf '%s\n' "$BODY" | token=evil repo=x/y pr=9 sha=bad body=bad root=/nonexistent ghome=/nonexistent gpath=/nonexistent v=1 f=1 round_re=. \
  bash "$rv" o/factory 7 "$SHA" >"$tmp/out" 2>"$tmp/err"; rc=$?; set -e
t [ "$rc" -eq 0 ]; t [ "$(cat "$tmp/gh.token")" = "$TOKEN" ]
t grep -qx 'repos/o/factory/pulls/7/reviews' "$tmp/gh.argv"; t grep -qx "commit_id=$SHA" "$tmp/gh.argv"
t [ "$(cat "$tmp/gh.stdin"; echo x)" = "${BODY}x" ]
t [ "$(grep -vxE '_|PWD|OLDPWD|SHLVL' "$tmp/gh.envnames" | tr '\n' ' ')" = "GH_CONFIG_DIR GH_PROMPT_DISABLED GH_TOKEN HOME PATH " ]

# ---- every verdict and round the merge gate reads is accepted; a body may be the round line alone
for v in APPROVE CHANGES ESCALATE; do for r in 1 2 3; do
  post "[Sentinel] Round $r/3 · $v" o/factory 7 "$SHA"; t [ "$rc" -eq 0 ]; t [ "$(cat "$tmp/gh.stdin")" = "[Sentinel] Round $r/3 · $v" ]
done; done

# ---- trailing blank lines are dropped; inner ones stay
reset; set +e; printf '[Sentinel] Round 1/3 · APPROVE\n\nAC1 PASS ok\n\n\n' | bash "$rv" o/factory 7 "$SHA" >"$tmp/out" 2>"$tmp/err"; rc=$?; set -e
t [ "$rc" -eq 0 ]; t [ "$(cat "$tmp/gh.stdin"; echo x)" = "$(printf '[Sentinel] Round 1/3 · APPROVE\n\nAC1 PASS ok')x" ]

# ---- the body must START with a round line the gate can read, or nothing is minted and nothing is posted (exit 2)
refused 2 "" o/factory 7 "$SHA"
refused 2 "LGTM" o/factory 7 "$SHA"
refused 2 "$(printf '\n[Sentinel] Round 1/3 · APPROVE')" o/factory 7 "$SHA"                    # blank first line
refused 2 " [Sentinel] Round 1/3 · APPROVE" o/factory 7 "$SHA"
refused 2 "[Sentinel] Round 4/3 · APPROVE" o/factory 7 "$SHA"
refused 2 "[Sentinel] Round 0/3 · APPROVE" o/factory 7 "$SHA"
refused 2 "[Sentinel] Round 1/3 · MAYBE" o/factory 7 "$SHA"
refused 2 "[Sentinel] Round 1/3 · approve" o/factory 7 "$SHA"
refused 2 "[Sentinel] Round 1/3 · APPROVE with notes" o/factory 7 "$SHA"                       # text after the verdict
refused 2 "[Sentinel] Round 1/3 - APPROVE" o/factory 7 "$SHA"                                  # the gate reads the middle dot only
refused 2 "$(printf '[Sentinel] Round 1/3 · APPROVE\r\nAC1 PASS')" o/factory 7 "$SHA"          # CRLF
refused 2 "Quoting: [Sentinel] Round 1/3 · APPROVE" o/factory 7 "$SHA"

# ---- bad arguments (exit 2): nothing minted, nothing posted
OK="[Sentinel] Round 1/3 · APPROVE"
refused 2 "$OK"; refused 2 "$OK" o/factory; refused 2 "$OK" o/factory 7
refused 2 "$OK" o/factory 7 "$SHA" extra
refused 2 "$OK" 'bad repo' 7 "$SHA"; refused 2 "$OK" o/factory/x 7 "$SHA"; refused 2 "$OK" factory 7 "$SHA"
refused 2 "$OK" ./factory 7 "$SHA"; refused 2 "$OK" ../factory 7 "$SHA"; refused 2 "$OK" o/. 7 "$SHA"; refused 2 "$OK" o/.. 7 "$SHA"   # never a path step in the API URL
refused 2 "$OK" o/factory 0 "$SHA"; refused 2 "$OK" o/factory 07 "$SHA"; refused 2 "$OK" o/factory abc "$SHA"
refused 2 "$OK" o/factory '7/reviews/9' "$SHA"; refused 2 "$OK" o/factory -7 "$SHA"
refused 2 "$OK" o/factory 7 abc1234; refused 2 "$OK" o/factory 7 "${SHA}0"; refused 2 "$OK" o/factory 7 "${SHA%?}G"
refused 2 "$OK" o/factory 7 "$(tr 'a-f' 'A-F' <<<"$SHA")"; refused 2 "$OK" o/factory 7 HEAD
refused 8 "$OK" other/factory 7 "$SHA"                                                         # not the Factory owner's repo: the token script refuses, so no token
# an exported function in the caller's environment: the token script refuses its caller, so nothing is posted
reset; set +e; printf '%s\n' "$OK" | bash -c 'f() { :; }; export -f f; bash "$1" o/factory 7 "$2"' _ "$rv" "$SHA" >"$tmp/out" 2>"$tmp/err"; rc=$?; set -e
t [ "$rc" -eq 8 ]; t bash -c '! [ -e "$1/gh.argv" ]' _ "$tmp"

# ---- kill switch on (exit 3): nothing minted, nothing posted
bash "$ks" on "test" >/dev/null
refused 3 "$OK" o/factory 7 "$SHA"
bash "$ks" off >/dev/null
post "$OK" o/factory 7 "$SHA"; t [ "$rc" -eq 0 ]

# ---- no token (exit 8): nothing posted, and the reason is on stderr
touch "$tmp/api-fail"; post "$OK" o/factory 7 "$SHA"; rm -f "$tmp/api-fail"
t [ "$rc" -eq 8 ]; t bash -c '! [ -e "$1/gh.argv" ]' _ "$tmp"; t grep -q 'Sentinel token missing' "$tmp/err"
mv "$cfg/app-sentinel.pem" "$cfg/k"; post "$OK" o/factory 7 "$SHA"; mv "$cfg/k" "$cfg/app-sentinel.pem"
t [ "$rc" -eq 8 ]; t bash -c '! [ -e "$1/gh.argv" ]' _ "$tmp"

# ---- GitHub refuses the post: gh's failure is the script's failure, and the token still never shows
touch "$tmp/gh-fail"; post "$OK" o/factory 7 "$SHA"; rm -f "$tmp/gh-fail"
t [ "$rc" -ne 0 ]; t grep -q 'HTTP 422' "$tmp/err"; t [ ! -s "$tmp/out" ]
t bash -c '! grep -qF "$TOKEN" "$1/out" "$1/err"' _ "$tmp"

# ---- start-up variables from the environment (exit 2): caller code never runs inside the script
: > "$tmp/empty.sh"
for sv in "BASH_ENV=$tmp/empty.sh" "ENV=$tmp/empty.sh" SHELLOPTS=xtrace BASHOPTS=extglob "PS4=+ "; do
  reset; set +e; printf '%s\n' "$OK" | env "$sv" bash "$rv" o/factory 7 "$SHA" >"$tmp/out" 2>"$tmp/err"; rc=$?; set -e
  t [ "$rc" -eq 2 ]; t bash -c '! [ -e "$1/curl.log" ] && ! [ -e "$1/gh.argv" ]' _ "$tmp"
done

# ---- works when called by a relative path (the token script resolves its caller)
reset; set +e; ( cd "$fr/skills/sentinel/scripts" && printf '%s\n' "$OK" | bash review.sh o/factory 7 "$SHA" >"$tmp/out" 2>"$tmp/err" ); rc=$?; set -e
t [ "$rc" -eq 0 ]; t posted

# ---- a changed copy of the script gets no token: main's copy (the remote stand-in, $fr) differs, so nothing is posted
mod="$tmp/mod"; mkdir -p "$mod"; cp -R "$fr/scripts" "$fr/skills" "$mod/"
echo '# one changed line' >> "$mod/skills/sentinel/scripts/review.sh"
reset; set +e; printf '%s\n' "$OK" | bash "$mod/skills/sentinel/scripts/review.sh" o/factory 7 "$SHA" >"$tmp/out" 2>"$tmp/err"; rc=$?; set -e
t [ "$rc" -eq 8 ]; t bash -c '! [ -e "$1/curl.log" ] && ! [ -e "$1/gh.argv" ]' _ "$tmp"
# ...and so does the right script under another name or folder (the token script allows one caller path only)
mkdir -p "$fr/skills/breach/scripts"; cp "$rv" "$fr/skills/breach/scripts/review.sh"; cp "$rv" "$fr/skills/sentinel/scripts/post.sh"
for alt in "$fr/skills/breach/scripts/review.sh" "$fr/skills/sentinel/scripts/post.sh"; do
  reset; set +e; printf '%s\n' "$OK" | bash "$alt" o/factory 7 "$SHA" >"$tmp/out" 2>"$tmp/err"; rc=$?; set -e
  t [ "$rc" -ne 0 ]; t bash -c '! [ -e "$1/curl.log" ] && ! [ -e "$1/gh.argv" ]' _ "$tmp"
done

# ---- the shipped script is on the risky-path list (a change to it always needs the Commander) and the skill uses it
t [ -f "$src" ]; t grep -qxF 'skills/sentinel/scripts/*' "$here/ops/risky-paths.txt"
t grep -q 'skills/sentinel/scripts/review.sh' "$here/skills/sentinel/SKILL.md"
t bash -c '! grep -nE "^[[:space:]]*gh pr review " "$1"' _ "$here/skills/sentinel/SKILL.md"    # the raw command is gone from the skill

echo "sentinel-review: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
