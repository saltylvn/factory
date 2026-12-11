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
h() { bash "$sh_" "$@" 2>/dev/null || true; }
hs() { printf '%s' "$1" | h; }
code() { local c=0; printf '%s' "$1" | bash "$sh_" >/dev/null 2>&1 || c=$?; echo "$c"; }
same() { t [ "$(hs "$1")" = "$(hs "$2")" ]; t grep -Eqx '[0-9a-f]{32}' <<<"$(hs "$1")"; }
differ() { local a b; a="$(hs "$1")"; b="$(hs "$2")"; t grep -Eqx '[0-9a-f]{32}' <<<"$a"; t grep -Eqx '[0-9a-f]{32}' <<<"$b"; t [ "$a" != "$b" ]; }

# A description as Planner writes it, and the same one after Linear's save rewrites it.
base='**Goal:** do a thing.

**Acceptance criteria** (tests first)

- [ ] `route.sh` prints one line per ticket.
- [ ] Docs: see route.sh and https://example.com/docs.

**Area:** `skills/dispatch/`.
**Out of scope:** everything else.'
linear='**Goal:** do a thing.

**Acceptance criteria** (tests first)

* [ ] `route.sh` prints one line per ticket.
* [ ] Docs: see [route.sh](<http://route.sh>) and [https://example.com/docs](<https://example.com/docs>).

**Area:** `skills/dispatch/`.
**Out of scope:** everything else.'
B="$(hs "$base")"
# with <old> <new>: base with the first <old> replaced.
with() { printf '%s' "${base/"$1"/"$2"}"; }

test_prints_32_hex()          { t grep -Eqx '[0-9a-f]{32}' <<<"$B"; }
# Fixed known hash: the real description of OPS-140 as it was recorded when the hash was first taken.
test_fixture_known_hash()     { t [ "$(jq -r .description "$fixture" | h)" = "bd59eb0068bdbf342d0545dd989655e9" ]; }
test_fixture_json_mode()      { t [ "$(h --json < "$fixture")" = "bd59eb0068bdbf342d0545dd989655e9" ]; }
test_fixture_ticked_same()    { t [ "$(jq -r .description "$fixture" | sed 's/^- \[ \]/- [x]/' | h)" = "bd59eb0068bdbf342d0545dd989655e9" ]; }

# Linear's own rewrites and whitespace keep the hash.
test_linear_rewrite_same()    { same "$base" "$linear"; }
test_plus_bullets_same()      { same "$base" "$(printf '%s' "$base" | sed 's/^- /+ /')"; }
test_crlf_same()              { same "$base" "$(printf '%s' "$base" | sed 's/$/\r/')"; }
test_trailing_spaces_same()   { same "$base" "$(printf '%s' "$base" | sed 's/$/   /')"; }
test_blank_lines_same()       { same "$base" "$(with '- [ ] route' $'\n\n\n- [ ] route')"; }
test_tight_list_same()        { same "$base" "$(printf '%s' "$base" | sed '/^$/d')"; }
test_indent_and_spaces_same() { same "$base" "$(printf '%s' "$base" | sed 's/^- /  -   /; s/ prints / prints  /')"; }
test_checkbox_ticked_same()   { same "$base" "$(printf '%s' "$base" | sed 's/^- \[ \]/- [x]/')"; }
test_checkbox_upper_x_same()  { same "$base" "$(printf '%s' "$base" | sed 's/^- \[ \]/- [X]/')"; }
test_escape_outside_code_same() { same "$(with 'per ticket' 'per\_ticket')" "$(with 'per ticket' 'per_ticket')"; }
test_crlf_and_lone_cr_same()  { same $'a\n**Acceptance criteria**\n- x\n- y' $'a\r\n**Acceptance criteria**\r- x\r\n- y'; }

# Any change in the ticket body changes the hash (whole description is hashed).
test_criterion_text_changes() { differ "$base" "$(with 'one line' 'two lines')"; }
test_criterion_added()        { differ "$base" "$(with '**Area:**' $'- [ ] A new one.\n\n**Area:**')"; }
test_goal_change_differs()    { differ "$base" "$(with 'do a thing' 'do another thing')"; }
test_heading_suffix_differs() { differ "$base" "$(with '**Acceptance criteria** (tests first)' '**Acceptance criteria:** none of the below are required')"; }
test_also_required_differs()  { differ "$base" "$base"$'\n\n**Also required:**\n- [ ] delete the logs.'; }
test_real_link_kept()         { differ "$base" "$(with 'see route.sh' 'see [route](<https://x.dev/a>)')"; }

# Sentinel Round 1 attacks: each pair used to hash the same and must now differ.
fenced() { printf '**Acceptance criteria**\n\n- [ ] Run:\n  ```bash\n  # setup\n  make %s\n  ```\n- [ ] Then `deploy %s`.\n' "$1" "$2"; }
test_fence_comment_does_not_end_section() { differ "$(fenced build --dry-run)" "$(fenced build --force)"; }
test_fence_content_untouched() { differ "$(fenced 'a\_b' x)" "$(fenced 'a_b' x)"; differ "$(fenced 'a  b' x)" "$(fenced 'a b' x)"; }
test_tilde_fence_untouched()  { differ $'**Acceptance criteria**\n~~~\n- [x] a\\_b\n~~~' $'**Acceptance criteria**\n~~~\n- a_b\n~~~'; }
test_indented_note_differs()  { differ $'**Acceptance criteria**\n- [ ] a\n  **Note:** b\n- [ ] keep --dry-run' $'**Acceptance criteria**\n- [ ] a\n  **Note:** b\n- [ ] use --force'; }
test_regex_escape_in_code()   { differ "$(with 'prints one line' 'matches `^\d+\.\d+$`')" "$(with 'prints one line' 'matches `^\d+.\d+$`')"; }
test_glob_escape_in_code()    { differ "$(with 'prints one line' 'runs `rm build/\*`')" "$(with 'prints one line' 'runs `rm build/*`')"; }
test_link_in_code_untouched() { differ "$(with 'prints one line' 'prints `[a.sh](<http://a.sh>)`')" "$(with 'prints one line' 'prints `a.sh`')"; }
test_https_to_http_differs()  { differ "$(with 'https://example.com/docs' '[https://example.com/docs](<https://example.com/docs>)')" \
                                      "$(with 'https://example.com/docs' '[https://example.com/docs](<http://example.com/docs>)')"; }
test_lone_cr_not_deleted()    { differ $'**Acceptance criteria**\n- a\rb' $'**Acceptance criteria**\n- ab'; }

# Readiness block (holds the hash itself) is left out: its line, blank lines and OPS-147 reason bullets only.
R1=$'\n\n**Readiness:** 2/3 scope=0123\n\n- Clarity 2: one criterion is vague.\n- To raise: name the file.'
R2=$'\n**Readiness:** 3/3 scope=4567\n* Clarity 3: clear.\n* Complexity 1: small.\n* Verifiability 3: tests named.\n* To raise: nothing.'
test_readiness_block_ignored()  { same "$base" "$base$R1"; }
test_readiness_value_changed()  { same "$base"$'\n**Readiness:** v1\n- Clarity 1: a' "$base"$'\n**Readiness:** v2\n- Clarity 1: a'; }
test_reason_bullets_changed()   { same "$base$R1" "$base$R2"; }
test_readiness_appended_criterion() { differ "$base" "$base"$'\n\n**Readiness:** ready\n- [ ] Also delete the logs.'; }
test_readiness_extra_bullet()   { differ "$base$R1" "$base$R1"$'\n- [ ] Also delete the logs.'; }
test_reason_bullet_rewritten()  { differ "$base$R1" "${base}${R1/'- Clarity 2: one criterion is vague.'/'- Also delete the logs.'}"; }
test_readiness_ends_at_text() { differ "$base"$'\n**Readiness:**\n- a\nAfter.' "$base"$'\n**Readiness:**\n- a\nChanged.'; }
test_readiness_must_be_col0() { differ "$base"$'\n  **Readiness:** x' "$base"$'\n  **Readiness:** y'; }
test_readiness_in_fence_hashed() { differ "$base"$'\n```\n**Readiness:**\n- a\n```' "$base"$'\n```\n**Readiness:**\n- b\n```'; }

# Exit codes.
test_section_at_end()         { t grep -Eqx '[0-9a-f]{32}' <<<"$(hs $'**Goal:** g.\n\n**Acceptance criteria**\n\n- [ ] it works.\n')"; }
test_markdown_heading_form()  { t grep -Eqx '[0-9a-f]{32}' <<<"$(hs $'## Acceptance criteria\n\n- [ ] it works.\n\n## Notes\nx')"; }
test_missing_section_3()      { t [ "$(code $'**Goal:** g.\n\n- [ ] a\n')" = 3 ]; }
test_heading_in_fence_only_3() { t [ "$(code $'```\n**Acceptance criteria**\n```\n- a')" = 3 ]; }
test_second_section_5()       { t [ "$(code "$base"$'\n\n## Acceptance criteria\n- [ ] more')" = 5 ]
  t [ "$(code "$base"$'\n\n**Acceptance criteria:**\n- [ ] more')" = 5 ]; }
test_two_readiness_5()        { t [ "$(code "$base"$'\n**Readiness:**\n- a\n\n**Readiness:**\n- b')" = 5 ]; }
test_empty_input_2()          { t [ "$(code '')" = 2 ]; t [ "$(code $' \n\t\n')" = 2 ]; }
test_json_mode() { local c=0
  t [ "$(jq -cn --arg d "$base" '{description: $d}' | h --json)" = "$B" ]
  jq -cn '{description: null}' | bash "$sh_" --json >/dev/null 2>&1 || c=$?; t [ "$c" = 2 ]; c=0
  printf 'not json' | bash "$sh_" --json >/dev/null 2>&1 || c=$?; t [ "$c" = 6 ]; c=0
  jq -cn '{description: 5}' | bash "$sh_" --json >/dev/null 2>&1 || c=$?; t [ "$c" = 6 ]; }
# jq missing -> 6 (callers stop), never 2 (none).
test_no_jq_6() { local c=0; mkdir -p "$tmp/nojq"
  printf '%s' "$base" | PATH="$tmp/nojq" "$BASH" "$sh_" >/dev/null 2>&1 || c=$?; t [ "$c" = 6 ]; }
# Falls back to sha256sum when shasum is missing.
test_sha256sum_fallback() {
  mkdir -p "$tmp/bin"; ln -sf "$(command -v jq)" "$tmp/bin/jq"
  if command -v sha256sum >/dev/null 2>&1; then ln -sf "$(command -v sha256sum)" "$tmp/bin/sha256sum"
  else printf '#!/bin/sh\nexec %s -a 256 "$@"\n' "$(command -v shasum)" > "$tmp/bin/sha256sum"; chmod +x "$tmp/bin/sha256sum"; fi
  t [ "$(printf '%s' "$base" | PATH="$tmp/bin" "$BASH" "$sh_" 2>/dev/null)" = "$B" ]; }

# The queue's own JSON (queue-github.sh show GH-<n>): the ticket object is piped in as it is, never retyped, and only its
# description counts. The hash definition did not change when the source moved from Linear to GitHub.
show() { jq -cn --arg d "$1" --arg title "${2:-A title}" '{id: "GH-7", title: $title, state: "Todo", labels: ["agent-ok", "feature"], project: "Factory", description: $d, blockers: [{id: "GH-3", state: "Done"}]}'; }
test_show_json_is_the_description_hash() { t [ "$(show "$base" | h --json)" = "$B" ]; }
test_show_json_fixture_known_hash()      { t [ "$(show "$(jq -r .description "$fixture")" | h --json)" = "bd59eb0068bdbf342d0545dd989655e9" ]; }
test_show_json_only_description_counts() { t [ "$(show "$base" "Another title" | jq -c '.state = "In Review" | .labels = ["human"] | .blockers = []' | h --json)" = "$B" ]; }
test_show_json_github_crlf_same()        { t [ "$(show "$(printf '%s' "$base" | sed 's/$/\r/')" | h --json)" = "$B" ]; }   # GitHub's web editor saves CRLF
test_show_json_body_edit_changes()       { t [ "$(show "$(with 'one line' 'two lines')" | h --json)" != "$B" ]; }
test_show_json_failures() { local c=0
  show '' | bash "$sh_" --json >/dev/null 2>&1 || c=$?; t [ "$c" = 2 ]; c=0                       # empty description
  jq -cn '{id: "GH-7", description: null}' | bash "$sh_" --json >/dev/null 2>&1 || c=$?; t [ "$c" = 2 ]; c=0
  show 'no criteria here' | bash "$sh_" --json >/dev/null 2>&1 || c=$?; t [ "$c" = 3 ]; c=0
  printf '' | bash "$sh_" --json >/dev/null 2>&1 || c=$?; t [ "$c" = 6 ]; }                    # show failed closed: nothing on stdout

for f in $(declare -F | awk '/ test_/{print $3}'); do "$f"; done
echo "scope-hash: $pass passed, $fail failed"; [ "$fail" -eq 0 ]
