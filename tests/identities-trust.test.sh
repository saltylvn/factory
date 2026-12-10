#!/usr/bin/env bash
# Tests for OPS-236 (token scripts run only code byte-identical to GitHub main) and OPS-241 (test-only overrides,
# cache hygiene, more registry rejections) on scripts/app-token.sh, linear-token.sh, trust-check.sh and identity.sh.
# $remote stands in for GitHub main (stub gh answers from it); $main is a local git checkout. No network, no real secrets.
set -euo pipefail
unset BASH_ENV ENV FACTORY_TESTING FACTORY_ROOT FACTORY_GH_OWNER FACTORY_CONFIG_DIR FACTORY_RUN_DIR; export -n PS4 2>/dev/null || true
here="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
# SLTY-256: the real config folder must be untouched by this run. Names, sizes and times only, never contents.
realcfg="${HOME:-/nonexistent}/.config/factory"
snap() { if [ -d "$realcfg" ]; then ls -laR "$realcfg" 2>/dev/null | cksum; else echo absent; fi; }
before="$(snap)"
t() { if "$@"; then pass=$((pass+1)); else echo "  FAIL: $*"; fail=$((fail+1)); fi; }
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.test GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.test
TOKEN="tok-TRUST-0123456789"; export TOKEN STUBLOG="$tmp/stub"

# ---- fixture
remote="$tmp/remote"; mkdir -p "$remote/scripts" "$remote/ops" "$remote/skills/breach/scripts" "$remote/skills/sentinel/scripts" "$remote/skills/dispatch/scripts" "$tmp/bin"
cp "$here/scripts/app-token.sh" "$here/scripts/identity.sh" "$here/scripts/linear-token.sh" "$here/scripts/trust-check.sh" "$remote/scripts/"
cp "$here/ops/identities.tsv" "$remote/ops/"
caller() { mkdir -p "$(dirname "$1/$2")"; printf '#!/usr/bin/env bash\nt="$(bash "$(cd -P -- "$(dirname -- "$0")/../../.." && pwd -P)/scripts/app-token.sh" "$@")" || exit $?\nprintf "%%s\\n" "$t"\n' > "$1/$2"; }
caller "$remote" skills/breach/scripts/breach-pr.sh; caller "$remote" skills/dispatch/scripts/merge-gate.sh
main="$tmp/main"; cp -R "$remote" "$main"
git -C "$main" init -q -b main && git -C "$main" add -A && git -C "$main" commit -qm fixture
git -C "$main" worktree add -q "$main/_worktrees/wt" -b wt                  # same bytes as main's, but under _worktrees/
wt="$main/_worktrees/wt"
caller "$main" skills/sentinel/scripts/review.sh                            # not on remote main: untracked
cp "$here/tests/fixtures/gh-trust.sh" "$tmp/bin/gh"; export GH_REMOTE_ROOT="$remote"
cat > "$tmp/bin/openssl" <<'EOS'
#!/usr/bin/env bash
case "$1" in base64) base64 | tr -d '\n' ;; dgst) cat >/dev/null; printf 'sig' ;; *) exit 1 ;; esac
EOS
cat > "$tmp/bin/curl" <<'EOS'
#!/usr/bin/env bash
{ printf '%s\n' "$@"; echo "--"; } >> "$STUBLOG.argv"
{ cat; echo "--"; } >> "$STUBLOG.in"
printf '{"access_token":"%s","token":"%s"}' "$TOKEN" "$TOKEN"
EOS
chmod +x "$tmp/bin/"*
home="$tmp/home"; cfg="$home/.config/factory"; mkdir -p "$cfg"
printf 'FACTORY_APP_ID=11\nFACTORY_APP_INSTALLATION_ID=22\n' > "$cfg/app.env"; echo "fake key" > "$cfg/agent-app.pem"
printf 'FACTORY_APP_ID=33\nFACTORY_APP_INSTALLATION_ID=44\n' > "$cfg/app-sentinel.env"; echo "fake key" > "$cfg/app-sentinel.pem"
printf 'FACTORY_APP_ID=55\nFACTORY_APP_INSTALLATION_ID=66\n' > "$cfg/app-merger.env"; echo "fake key" > "$cfg/app-merger.pem"
printf 'LINEAR_CLIENT_ID=cid\nLINEAR_CLIENT_SECRET=SECRET-xyz-987\n' > "$cfg/linear-sentinel.env"
chmod 600 "$cfg"/*
# real <VAR=val...> <command...>: FACTORY_TESTING=1, because (OPS-244) without it the token scripts reset PATH and
# never find the stubs. realnf: no flag, as in production: fixed PATH, the real gh (an unauthenticated lookup that
# fails closed), FACTORY_* overrides ignored.
real() { env HOME="$home" PATH="$tmp/bin:$PATH" FACTORY_TESTING=1 "$@"; }
realnf() { env HOME="$home" PATH="$tmp/bin:$PATH" "$@"; }
rc() { rm -f "$STUBLOG".argv "$STUBLOG".in; set +e; "$@" >"$tmp/out" 2>"$tmp/err"; mrc=$?; set -e; }
minted() { [ "$mrc" -eq 0 ] && [ "$(cat "$tmp/out")" = "$TOKEN" ] && [ -s "$STUBLOG.in" ]; }
refused10() { [ "$mrc" -eq 10 ] && [ ! -e "$STUBLOG.in" ] && ! grep -q "$TOKEN" "$tmp/out" "$tmp/err"; }
pr="skills/breach/scripts/breach-pr.sh"; mg="skills/dispatch/scripts/merge-gate.sh"; rv="skills/sentinel/scripts/review.sh"

# ---- OPS-236: app-token.sh trusts only code byte-identical to GitHub main's copy, never a local ref
rc real bash "$main/$pr" breacher saltylvn/x;       t minted
rc real bash "$main/$mg" merger saltylvn/x;         t minted
rc real bash "$wt/$pr" breacher saltylvn/x;         t refused10                                                    # caller in a worktree
echo "# edit" >> "$main/$pr"
rc real bash "$main/$pr" breacher saltylvn/x;       t refused10; t grep -q 'differs from' "$tmp/err"               # modified
git -C "$main" checkout -q -- "$pr"
rc real bash "$main/$rv" sentinel saltylvn/x;       t refused10                                                    # not on main (untracked)
mv "$main/$mg" "$tmp/mg.sh"; ln -s "$tmp/mg.sh" "$main/$mg"
rc real bash "$main/$mg" merger saltylvn/x;         t refused10                                                    # symlink
rm "$main/$mg"; git -C "$main" checkout -q -- "$mg"
# The case above is stopped earlier, by the parent-script check (the open script resolves to the link's target). To reach
# trust-check's own symlink rule (OPS-244), a legitimate caller runs a token script that is itself a symlink.
mv "$main/scripts/app-token.sh" "$main/scripts/app-token-real.sh"; ln -s app-token-real.sh "$main/scripts/app-token.sh"
rc real bash "$main/$pr" breacher saltylvn/x;       t refused10; t grep -q 'not a regular file: app-token.sh' "$tmp/err"   # symlinked token script
rm "$main/scripts/app-token.sh" "$main/scripts/app-token-real.sh"; git -C "$main" checkout -q -- scripts/app-token.sh
for f in scripts/app-token.sh scripts/trust-check.sh; do                                                           # the token script and the helper
  echo "# edit" >> "$main/$f"; rc real bash "$main/$pr" breacher saltylvn/x; t refused10; git -C "$main" checkout -q -- "$f"
done
# a standalone clone elsewhere with a forged origin/main
git clone -q "$main" "$tmp/evil" 2>/dev/null; echo "# evil" >> "$tmp/evil/$pr"
git -C "$tmp/evil" commit -qam evil; git -C "$tmp/evil" update-ref refs/remotes/origin/main HEAD
rc real bash "$tmp/evil/$pr" breacher saltylvn/x;   t refused10                                                    # modified caller
caller "$tmp/evil" "$rv"; git -C "$tmp/evil" add -A; git -C "$tmp/evil" commit -qm rv; git -C "$tmp/evil" update-ref refs/remotes/origin/main HEAD
rc real bash "$tmp/evil/$rv" sentinel saltylvn/x;   t refused10                                                    # a caller main does not have
git -C "$tmp/evil" reset -q --hard "$(git -C "$main" rev-parse HEAD)"; git -C "$tmp/evil" update-ref refs/remotes/origin/main HEAD
rc real bash "$tmp/evil/$pr" breacher saltylvn/x;   t minted                                                       # byte-identical copy: harmless
# a forged local origin/main in the real checkout
echo "# evil" >> "$main/$pr"; git -C "$main" commit -qam evil; git -C "$main" update-ref refs/remotes/origin/main HEAD
rc real bash "$main/$pr" breacher saltylvn/x;       t refused10
# a PATH-shimmed git that claims every file matches, and `git replace`, must not change the answer
mkdir -p "$tmp/shim"; printf '#!/usr/bin/env bash\ngrep -q hash-object <<<"$*" && { /usr/bin/git hash-object --stdin < "%s/%s"; exit 0; }\nexec /usr/bin/git "$@"\n' "$remote" "$pr" > "$tmp/shim/git"; chmod +x "$tmp/shim/git"
rc env FACTORY_TESTING=1 HOME="$home" PATH="$tmp/shim:$tmp/bin:$PATH" bash "$main/$pr" breacher saltylvn/x;  t refused10
git -C "$main" replace "$(git -C "$main" rev-parse HEAD:"$pr")" "$(git -C "$main" rev-parse HEAD~1:"$pr")"
rc real bash "$main/$pr" breacher saltylvn/x;       t refused10
git -C "$main" replace -d "$(git -C "$main" rev-parse HEAD:"$pr")"; git -C "$main" reset -q --hard HEAD~1; git -C "$main" update-ref -d refs/remotes/origin/main
rc real bash "$main/$pr" breacher saltylvn/x;       t minted                                                       # back to normal
# fail closed: GitHub unreachable, odd answer, gh missing
rc real GH_STUB_MODE=fail bash "$main/$pr" breacher saltylvn/x;     t refused10
rc real GH_STUB_MODE=badjson bash "$main/$pr" breacher saltylvn/x;  t refused10
mkdir -p "$tmp/nogh"; cp "$tmp/bin/openssl" "$tmp/bin/curl" "$tmp/nogh/"
rc env FACTORY_TESTING=1 HOME="$home" PATH="$tmp/nogh:/usr/bin:/bin:/usr/sbin:/sbin" /bin/bash "$main/$pr" breacher saltylvn/x;  t refused10

# ---- OPS-236: linear-token.sh runs only byte-identical code
lt="$main/scripts/linear-token.sh"
rc real bash "$lt" sentinel;                        t [ "$mrc" -eq 0 ]; t grep -q "Bearer $TOKEN" "$tmp/out"
rm -rf "$cfg/run"
rc real bash "$wt/scripts/linear-token.sh" sentinel; t [ "$mrc" -eq 10 ]; t [ ! -e "$STUBLOG.in" ]                  # in a worktree
for f in scripts/linear-token.sh scripts/identity.sh scripts/trust-check.sh; do
  echo "# edit" >> "$main/$f"; rc real bash "$lt" sentinel; t [ "$mrc" -eq 10 ]; t [ ! -e "$STUBLOG.in" ]; git -C "$main" checkout -q -- "$f"
done
mv "$lt" "$tmp/lt.sh"; ln -s "$tmp/lt.sh" "$lt"; rc real bash "$lt" sentinel; t [ "$mrc" -eq 10 ]                   # symlink
rm "$lt"; git -C "$main" checkout -q -- scripts/linear-token.sh
rc real GH_STUB_MODE=fail bash "$lt" sentinel;      t [ "$mrc" -eq 10 ]
rc real bash "$lt" sentinel;                        t [ "$mrc" -eq 0 ]

# ---- OPS-241: overrides are test-only
mkdir -p "$tmp/cfg2"
rc realnf FACTORY_GH_OWNER=o bash "$main/$pr" breacher o/x;                                t [ "$mrc" -eq 2 ]   # owner override ignored without the flag
rc real FACTORY_TESTING=1 FACTORY_GH_OWNER=o bash "$main/$pr" breacher o/x;                t minted             # honoured with it
# SLTY-256: a no-flag run uses the real gh and, past the trust check, the real ~/.config/factory (HOME comes from the user
# database, so $home cannot redirect it). So no-flag cases run only where trust refuses before gh and config (a caller under
# _worktrees/: exit 10, offline); "override ignored" is proved from the source: the scrub precedes the first override read.
rc realnf FACTORY_CONFIG_DIR="$tmp/cfg2" bash "$wt/$pr" breacher saltylvn/x;               t [ "$mrc" -eq 10 ]; t [ ! -e "$STUBLOG.in" ]
for f in app-token linear-token; do
  s="$here/scripts/$f.sh"
  scrub="$(grep -n -m1 'FACTORY_TESTING:-}" == 1 \]\] || unset FACTORY_GH_OWNER FACTORY_CONFIG_DIR FACTORY_ROOT FACTORY_RUN_DIR' "$s" | cut -d: -f1)"
  first="$(grep -n -m1 -E '^[^#]*\$\{FACTORY_(CONFIG_DIR|RUN_DIR|ROOT|GH_OWNER):-' "$s" | cut -d: -f1)"
  t [ -n "$scrub" ]; t [ -n "$first" ]; t [ "${scrub:-999999}" -lt "${first:-0}" ]
done
rc real FACTORY_TESTING=1 FACTORY_CONFIG_DIR="$tmp/cfg2" bash "$main/$pr" breacher saltylvn/x; t [ "$mrc" -eq 8 ]   # honoured: empty dir
rc realnf FACTORY_RUN_DIR="$tmp/runx" FACTORY_CONFIG_DIR="$tmp/cfg2" bash "$wt/scripts/linear-token.sh" sentinel;  t [ "$mrc" -eq 10 ]; t [ ! -e "$tmp/runx" ]
rc realnf FACTORY_ROOT="$tmp/nowhere" bash "$wt/scripts/linear-token.sh" sentinel;         t [ "$mrc" -eq 10 ]
rc realnf FACTORY_ROOT="$tmp/nowhere" bash "$main/scripts/identity.sh" validate;           t [ "$mrc" -eq 0 ]   # identity.sh too
rc real FACTORY_TESTING=1 FACTORY_ROOT="$tmp/nowhere" bash "$main/scripts/identity.sh" validate; t [ "$mrc" -eq 3 ]   # honoured: no registry there
# default owner path (restores the coverage lost in tests/breach.test.sh): saltylvn/x accepted, other/x refused
rc real bash "$main/$pr" breacher saltylvn/x;       t minted
rc real bash "$main/$pr" breacher other/x;          t [ "$mrc" -eq 2 ]; t [ ! -e "$STUBLOG.in" ]

# ---- OPS-241: Linear cache hygiene (testing mode, own run dir)
run="$tmp/run"; c="$run/linear-sentinel.token"
ltt() { rc real FACTORY_TESTING=1 FACTORY_RUN_DIR="$run" "$@" bash "$lt" sentinel; }
age() { local e=$(( $(date +%s) - $2 )); touch -t "$(date -d "@$e" +%Y%m%d%H%M.%S 2>/dev/null || date -r "$e" +%Y%m%d%H%M.%S)" "$1"; }
ltt;                                                t [ "$mrc" -eq 0 ]
ltt;                                                t [ ! -e "$STUBLOG.in" ]                                         # fresh: cached
age "$c" 7200; ltt FACTORY_LINEAR_CACHE_MAX_SEC=999999999                                                            # clamped to 3600: 2h old is stale
t [ "$mrc" -eq 0 ]; t grep -q 'oauth/revoke' "$STUBLOG.argv"; t grep -q "token=$TOKEN" "$STUBLOG.in"                 # revoked before replaced
t bash -c '! grep -q "$TOKEN" "$1"' _ "$STUBLOG.argv"                                                                # revoke argv is token-free
age "$c" 7200; ltt FACTORY_LINEAR_CACHE_MAX_SEC=00000000000000007200;  t grep -q 'oauth/revoke' "$STUBLOG.argv"       # long and zero-padded still clamped
chmod 644 "$c"; ltt                                                                                                  # too-open mode: revoked, replaced at 600
t [ "$mrc" -eq 0 ]; t grep -q 'oauth/revoke' "$STUBLOG.argv"; t [ "$(ls -l "$c" | cut -c1-10)" = "-rw-------" ]
ltt FACTORY_LINEAR_CACHE_MAX_SEC=abc;               t [ "$mrc" -eq 8 ]
rc real FACTORY_TESTING=1 FACTORY_RUN_DIR="$run" bash "$lt" sentinel --revoke
t [ "$mrc" -eq 0 ]; t grep -q 'oauth/revoke' "$STUBLOG.argv"; t bash -c '! grep -q "$TOKEN" "$1"' _ "$STUBLOG.argv"  # revoke argv token-free

# ---- OPS-241: identity.sh rejections
export FACTORY_TESTING=1 FACTORY_ROOT="$tmp/reg"; mkdir -p "$FACTORY_ROOT/ops"; idf="$FACTORY_ROOT/ops/identities.tsv"; id="$here/scripts/identity.sh"
code_of() { set +e; "$@" >/dev/null 2>&1; local c=$?; set -e; echo "$c"; }
tl() { awk -F'\t' -v r="$1" '$1 == r && !/^#/ { for (i = 6; i <= 15; i++) printf "%s%s", (i > 6 ? "\t" : ""), $i }' "$here/ops/identities.tsv"; }   # the OPS-196 columns of a role
rows() { local r; for r in commander breacher sentinel merger overwatch planner recon build-team review-team complete dispatch; do printf '%s\t-\t-\t-\t-\t%s\n' "$r" "$(tl "$r")"; done; }
bad3() { t [ "$(code_of bash "$id" validate)" -eq 3 ]; t [ "$(code_of bash "$id" role-of github 111)" -eq 3 ]; }
{ rows | grep -v '^recon'; printf 'recon\t-\t-\t-\t-\t%s\n' "$(tl recon)"; } > "$idf"; t [ "$(code_of bash "$id" validate)" -eq 0 ]   # control
{ rows | grep -v '^recon'; printf 'recon\xc2\xa0\t-\t-\t-\t-\t%s\n' "$(tl recon)"; } > "$idf"; bad3                            # NBSP in the role
{ rows | grep -v '^recon'; printf 'recon\t-\t-\t-\xc2\xa0\t-\t%s\n' "$(tl recon)"; } > "$idf"; bad3                            # NBSP inside a field
{ rows | grep -v '^recon'; printf 'recon\t-\t-\t-\t-\000junk\t%s\n' "$(tl recon)"; } > "$idf"; bad3                            # NUL hides the rest of a row
{ printf '\xef\xbb\xbf# header\n'; rows; } > "$idf"; bad3                                                    # BOM before the header
{ printf '\xef\xbb\xbf'; rows; } > "$idf"; bad3                                                              # BOM before the first role
{ rows | grep -v '^sentinel'; printf 'Sentinel\t-\t-\t-\t-\t%s\n' "$(tl sentinel)"; } > "$idf"; bad3                              # mixed-case role
{ rows | grep -v '^sentinel'; printf 'SENTINEL\t-\t-\t-\t-\t%s\n' "$(tl sentinel)"; } > "$idf"; bad3
# a login equal to another role's user id is rejected at validate (role-of github would be ambiguous)
{ rows | grep -v -e '^planner' -e '^recon'; printf 'planner\t-\t111\t-\t-\t%s\nrecon\t111\t-\t-\t-\t%s\n' "$(tl planner)" "$(tl recon)"; } > "$idf"; bad3
{ rows | grep -v -e '^planner' -e '^recon'; printf 'planner\tbot-a\t111\t-\t-\t%s\nrecon\tbot-b\t222\t-\t-\t%s\n' "$(tl planner)" "$(tl recon)"; } > "$idf"
t [ "$(code_of bash "$id" validate)" -eq 0 ]; t [ "$(bash "$id" role-of github 111)" = planner ]                # control: distinct ids stay fine
t [ "$(snap)" = "$before" ]   # SLTY-256: nothing touched the real ~/.config/factory
echo "identities-trust: $pass passed, $fail failed"; [ "$fail" -eq 0 ]
