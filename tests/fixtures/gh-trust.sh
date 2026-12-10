#!/usr/bin/env bash
# Test fixture (OPS-236): a stand-in for the GitHub CLI used by scripts/trust-check.sh. Its "api" subcommand answers
# the contents lookup (repos/O/R/contents/<path>?ref=REF) from a local directory that stands in for the copy merged on
# GitHub main; any other subcommand goes to $GH_FALLBACK.
# Remote copy of <path>: $FACTORY_ROOT/<path> if it exists, else $GH_REMOTE_ROOT/<path>. No network.
# Env: GH_STUB_MODE=fail (HTTP 502) | badjson. Anything but saltylvn/the-factory at refs/heads/main on github.com is a 404.
set -euo pipefail
if [ "${1:-}" != api ]; then exec "${GH_FALLBACK:?}" "$@"; fi
shift; host=""; url=""
while [ $# -gt 0 ]; do case "$1" in --hostname) host="$2"; shift 2 ;; *) url="$1"; shift ;; esac; done
[ "${GH_STUB_MODE:-}" != fail ] || { echo "HTTP 502: Bad Gateway" >&2; exit 1; }
[ "${GH_STUB_MODE:-}" != badjson ] || { echo '<html>not json</html>'; exit 0; }
notfound() { echo '{"message":"Not Found","status":"404"}'; echo "gh: Not Found (HTTP 404)" >&2; exit 1; }
[ "$host" = github.com ] || notfound
case "$url" in repos/saltylvn/the-factory/contents/*"?ref=refs/heads/main") ;; *) notfound ;; esac
rel="${url#repos/saltylvn/the-factory/contents/}"; rel="${rel%%\?*}"
f="${FACTORY_ROOT:-/nonexistent}/$rel"; [ -f "$f" ] || f="${GH_REMOTE_ROOT:-/nonexistent}/$rel"; [ -f "$f" ] || notfound
sha="$(env -i PATH="$PATH" git hash-object --stdin < "$f")"
jq -n --arg p "$rel" --arg s "$sha" '{type: "file", path: $p, sha: $s, encoding: "base64", content: ""}'
