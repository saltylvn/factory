#!/usr/bin/env bash
# Test fixture (OPS-238): what `gh api repos/<o>/<r>/contents/ops/dispatch.env?ref=refs/heads/main` returns, built from a local
# file that stands in for the copy merged on the remote default branch. No network.
# Usage: gh-contents.sh <file>      (REMOTE_PATH = the repo path it claims to be, default ops/dispatch.env)
# Env: REMOTE_MODE = ok (default) | fail (HTTP 502) | dir (a directory entry) | badsha (sha of other content) |
#      badsize (size off by one) | badjson (not JSON) | nocontent (encoding "none", as for a file over 1 MB).
# A missing <file> is HTTP 404, exit 1, like GitHub.
set -euo pipefail
f="$1"; mode="${REMOTE_MODE:-ok}"
[ "$mode" != fail ] || { echo "HTTP 502: Bad Gateway" >&2; exit 1; }
[ "$mode" != badjson ] || { echo '<html>not json</html>'; exit 0; }
[ -f "$f" ] || { echo '{"message":"Not Found","status":"404"}'; echo "gh: Not Found (HTTP 404)" >&2; exit 1; }
blobsha() { env -i PATH="$PATH" git hash-object --stdin; }   # no GIT_* from the test can change the hash
sha="$(blobsha < "$f")"; size="$(wc -c < "$f" | tr -d ' ')"
content="$(base64 < "$f" | tr -d '\n' | fold -w 60)"   # GitHub wraps the base64 at 60 characters
case "$mode" in
  dir) jq -n '[{type: "file", path: "ops/dispatch.env/x"}]'; exit 0 ;;
  badsha) sha="$(printf 'MERGE_GATE_ENABLED=1\n' | blobsha)" ;;
  badsize) size=$((size + 1)) ;;
esac
enc=base64; [ "$mode" != nocontent ] || { enc=none; content=""; }
rp="${REMOTE_PATH:-ops/dispatch.env}"
jq -n --arg c "$content" --arg s "$sha" --argjson n "$size" --arg e "$enc" --arg p "$rp" \
  '{type: "file", name: ($p | split("/") | last), path: $p, encoding: $e, content: $c, sha: $s, size: $n}'
