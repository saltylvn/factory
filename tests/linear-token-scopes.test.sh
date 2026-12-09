#!/usr/bin/env bash
# Tests for OPS-248: linear-token.sh requests a least-privilege scope per role; a role with no scope row is refused.
# Stub curl and gh, fake config, throwaway factory root: no network, no real secrets.
set -euo pipefail
unset BASH_ENV ENV; export -n PS4 2>/dev/null || true
here="$(cd "$(dirname "$0")/.." && pwd)"
export FACTORY_TESTING=1
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
t() { if "$@"; then pass=$((pass+1)); else echo "  FAIL: $*"; fail=$((fail+1)); fi; }
export FACTORY_ROOT="$tmp/fr"; fr="$FACTORY_ROOT"; cfg="$tmp/cfg"
mkdir -p "$fr/scripts" "$fr/ops" "$tmp/bin" "$cfg"
cp "$here/scripts/linear-token.sh" "$here/scripts/identity.sh" "$here/scripts/trust-check.sh" "$fr/scripts/"
cp "$here/ops/identities.tsv" "$fr/ops/"
cat > "$tmp/bin/curl" <<'STUB'
#!/usr/bin/env bash
{ printf '%s\n' "$@"; cat; } > "$FACTORY_ROOT/curl.log"
printf '{"access_token":"tok-0123456789"}'
STUB
cp "$here/tests/fixtures/gh-trust.sh" "$tmp/bin/gh"; chmod +x "$tmp/bin/"*
export FACTORY_GH_OWNER=o
lin() { FACTORY_CONFIG_DIR="$cfg" FACTORY_RUN_DIR="$tmp/run" PATH="$tmp/bin:$PATH" bash "$fr/scripts/linear-token.sh" "$@"; }
mint() { rm -rf "$fr/curl.log" "$tmp/run"; set +e; lin "$1" >"$tmp/out" 2>"$tmp/err"; mrc=$?; set -e; }
scope_sent() { grep -o 'scope=[^&]*$' "$fr/curl.log"; }

want() { # <role> <scope as sent, comma-separated, as Linear documents>
  printf 'LINEAR_CLIENT_ID=cid\nLINEAR_CLIENT_SECRET=s3cret\n' > "$cfg/linear-$1.env"; chmod 600 "$cfg/linear-$1.env"
  mint "$1"
  t [ "$mrc" -eq 0 ]; t [ "$(scope_sent)" = "scope=$2" ]
}
want recon 'read,write'          # edits tickets (state, labels); Linear has no narrower update scope
want overwatch 'read'            # forbidden to comment, label or change status
want sentinel 'read,write'       # moves state and replaces labels
want merger 'read'               # no Linear call anywhere in the repo
want planner 'read,write'
want breacher 'read,write'
want commander 'read'
# read-only roles never carry write or comments
for r in overwatch merger commander; do
  mint "$r"; t bash -c '! grep -Eq "scope=.*(write|comments)" "$1"' _ "$fr/curl.log"
done
# a registry role with no scope row is refused before any config read or API call
printf 'ghost\t-\t-\t-\t-\n' >> "$fr/ops/identities.tsv"
mint ghost; t [ "$mrc" -eq 2 ]; t [ ! -e "$fr/curl.log" ]; t grep -q "unknown role 'ghost'\|no Linear scope defined for role 'ghost'" "$tmp/err"
mint nobody; t [ "$mrc" -eq 2 ]; t [ ! -e "$fr/curl.log" ]; t grep -q "unknown role 'nobody'" "$tmp/err"
echo "linear-token-scopes: $pass passed, $fail failed"; [ "$fail" -eq 0 ]
