#!/usr/bin/env bash
# Tests for skills/approve/scripts/scope-hash.sh (the approved scope revision, OPS-140).
# Usage: bash tests/scope-hash.test.sh
set -euo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
sh_="$here/skills/approve/scripts/scope-hash.sh"
fixture="$here/tests/fixtures/scope-hash/ops-140.json"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
t() { if "$@"; then pass=$((pass+1)); else echo "  FAIL: ${FUNCNAME[1]:-}: $*"; fail=$((fail+1)); fi; }
h() { bash "$sh_" 2>/dev/null; }
code() { local c=0; printf '%s' "$1" | bash "$sh_" >/dev/null 2>&1 || c=$?; echo "$c"; }

# A description as Planner writes it, and the same one after Linear's save rewrites it.
base='**Goal:** do a thing.

**Acceptance criteria** (tests first)

- [ ] `route.sh` prints one line per ticket.
- [ ] Docs: see route.sh and https://example.com/docs.

**Area:** `skills/dispatch/`.
**Out of scope:** everything else.'
linear='**Goal:** do a thing, reworded.

**Acceptance criteria** (tests first)

* [ ] `route.sh` prints one line per ticket.
* [ ] Docs: see [route.sh](<http://route.sh>) and [https://example.com/docs](<https://example.com/docs>).

**Area:** `skills/dispatch/`, `tests/`.
**Out of scope:** everything else.'
B="$(printf "%s" "$base" | h || true)"

test_prints_12_hex()          { t grep -Eqx '[0-9a-f]{12}' <<<"$B"; }
# Fixed known hash: the real description of OPS-140 exactly as Linear's get_issue returned it.
test_fixture_known_hash()     { t [ "$(jq -r .description "$fixture" | h)" = "6c098f73b6ab" ]; }
test_fixture_ticked_same()    { t [ "$(jq -r .description "$fixture" | sed 's/^- \[ \]/- [x]/' | h)" = "6c098f73b6ab" ]; }
test_linear_rewrite_same()    { t [ "$(printf '%s' "$linear" | h)" = "$B" ]; }
test_plus_bullets_same()      { t [ "$(printf '%s' "$base" | sed 's/^- /+ /' | h)" = "$B" ]; }
test_crlf_same()              { t [ "$(printf '%s' "$base" | sed 's/$/\r/' | h)" = "$B" ]; }
test_trailing_spaces_same()   { t [ "$(printf '%s' "$base" | sed 's/$/   /' | h)" = "$B" ]; }
test_blank_lines_same()       { t [ "$(printf '%s' "$base" | sed 's/^- \[ \] route/\n\n\n- [ ] route/' | h)" = "$B" ]; }
test_tight_list_same()        { t [ "$(printf '%s' "$base" | sed '/^$/d' | h)" = "$B" ]; }
test_indent_and_spaces_same() { t [ "$(printf '%s' "$base" | sed 's/^- /  -   /; s/ prints / prints  /' | h)" = "$B" ]; }
test_checkbox_ticked_same()   { t [ "$(printf '%s' "$base" | sed 's/^- \[ \]/- [x]/' | h)" = "$B" ]; }
test_checkbox_upper_x_same()  { t [ "$(printf '%s' "$base" | sed 's/^- \[ \]/- [X]/' | h)" = "$B" ]; }
test_escaped_markdown_same()  { t [ "$(printf '%s' "${base/per ticket/per\\_ticket}" | h)" = "$(printf '%s' "${base/per ticket/per_ticket}" | h)" ]; }
test_heading_with_colon_same() { t [ "$(printf '%s' "${base/'**Acceptance criteria** (tests first)'/'**Acceptance criteria:**'}" | h)" = "$B" ]; }
test_criterion_text_changes() { t [ "$(printf '%s' "${base/one line/two lines}" | h)" != "$B" ]; }
test_criterion_added()        { t [ "$(printf '%s' "${base/'**Area:**'/$'- [ ] A new one.\n\n**Area:**'}" | h)" != "$B" ]; }
test_real_link_kept()         { t [ "$(printf '%s' "${base/'see route.sh'/'see [route](<https://x.dev/a>)'}" | h)" != "$B" ]; }
test_section_at_end() {
  local d=$'**Goal:** g.\n\n**Acceptance criteria**\n\n- [ ] `route.sh` prints one line per ticket.\n- [ ] Docs: see route.sh and https://example.com/docs.\n'
  t [ "$(printf '%s' "$d" | h)" = "$B" ]; }
test_markdown_heading_form()  { local d=$'## Acceptance criteria\n\n- [ ] `route.sh` prints one line per ticket.\n- [ ] Docs: see route.sh and https://example.com/docs.\n\n## Notes\nx'
  t [ "$(printf '%s' "$d" | h)" = "$B" ]; }
test_missing_section_3()      { t [ "$(code $'**Goal:** g.\n\n- [ ] a\n')" = 3 ]; }
test_empty_section_3()        { t [ "$(code $'**Acceptance criteria**\n\n**Area:** x\n')" = 3 ]; }
test_empty_input_2()          { t [ "$(code '')" = 2 ]; t [ "$(code $' \n\t\n')" = 2 ]; }
# Falls back to sha256sum when shasum is missing.
test_sha256sum_fallback() {
  mkdir -p "$tmp/bin"; ln -sf "$(command -v jq)" "$tmp/bin/jq"
  if command -v sha256sum >/dev/null 2>&1; then ln -sf "$(command -v sha256sum)" "$tmp/bin/sha256sum"
  else printf '#!/bin/sh\nexec %s -a 256 "$@"\n' "$(command -v shasum)" > "$tmp/bin/sha256sum"; chmod +x "$tmp/bin/sha256sum"; fi
  t [ "$(printf '%s' "$base" | PATH="$tmp/bin" "$BASH" "$sh_" 2>/dev/null)" = "$B" ]; }

for f in $(declare -F | awk '/ test_/{print $3}'); do "$f"; done
echo "scope-hash: $pass passed, $fail failed"; [ "$fail" -eq 0 ]
