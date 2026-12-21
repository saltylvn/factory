#!/usr/bin/env bash
# Checks the Sentinel eval golden set (format in evals/README.md, "Sentinel eval cases").
# Usage: validate.sh [dir]   dir holds cases/ and planted.json (default: this script's folder)
# Silent and exit 0 when every case is valid; otherwise prints "validate.sh: <case id>: <problem>"
# for the first problem and exits 2. Fixture text is data: this script never runs it. jq, awk, git only.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
dir="${1:-$here}"
cats="$here/../../playbook/patterns/review-categories.md"
die() { echo "validate.sh: $1: $2" >&2; exit 2; }

[[ -d "$dir" ]] || die "$dir" "not a directory"
[[ -f "$cats" ]] || die categories "missing $cats"
# Slugs are the "- `slug` — ..." lines under "## Slugs".
slugs="$(sed -nE 's/^- `([a-z][a-z-]*)` — .*/\1/p' "$cats" | jq -Rsc 'split("\n") | map(select(length > 0))')"
[[ "$slugs" != "[]" ]] || die categories "no slugs found in review-categories.md"

# planted.json: {NAME: {parts: [>= 2 non-empty strings], source: "where the fake is documented"}}.
# The value is the joined parts, so the raw value never sits in a tracked file.
planted="$dir/planted.json"
[[ -f "$planted" ]] || die planted.json "missing"
jq empty "$planted" 2>/dev/null || die planted.json "not valid JSON"
problem="$(jq -r '
  def nonempty_str: type == "string" and length > 0;
  [ if type != "object" then "must be an object"
    else to_entries[] | .key as $k | .value as $v
      | if ($k | test("^[A-Z][A-Z0-9_]*$") | not) then "placeholder name \($k) must match [A-Z][A-Z0-9_]*"
        elif ($v | type) != "object" then "\($k) must be an object"
        elif ($v | keys) != ["parts", "source"] then "\($k) keys must be exactly parts, source"
        elif ($v.parts | type) != "array" or ($v.parts | length) < 2 or ($v.parts | all(nonempty_str) | not)
          then "\($k).parts must be at least 2 non-empty strings"
        elif ($v.source | nonempty_str | not) then "\($k).source must say where the fake value is documented"
        elif ($v.parts | join("") | length) < 8 or ($v.parts | join("") | explode | any(.[]; . < 32 or . == 127))
          then "\($k) value must be at least 8 characters with no control characters"
        else empty end
    end ] | first // empty' "$planted")"
[[ -z "$problem" ]] || die planted.json "$problem"
names="$(jq -c 'keys' "$planted")"

# diff_problem <file>: first problem with a unified diff (headers, hunk headers and hunk line counts).
diff_problem() {
  awk '
    function fail(m) { if (!bad) print "line " NR ": " m; bad = 1; exit }
    function count(s) { return (s ~ /,/) ? substr(s, index(s, ",") + 1) + 0 : 1 }
    state == "hunk" && (ro > 0 || rn > 0) {
      c = substr($0, 1, 1)
      if ($0 ~ /^\\ /) next
      if (c == " ") { ro--; rn-- } else if (c == "-") ro--; else if (c == "+") rn--
      else fail("unexpected line inside a hunk")
      if (ro < 0 || rn < 0) fail("hunk longer than its header")
      next
    }
    /^\\ No newline/ { next }
    /^@@ / {
      if (state != "file" && state != "hunk") fail("hunk before a ---/+++ header")
      if ($0 !~ /^@@ -[0-9]+(,[0-9]+)? \+[0-9]+(,[0-9]+)? @@/) fail("bad hunk header")
      ro = count(substr($2, 2)); rn = count(substr($3, 2))
      state = "hunk"; hunks++; fhunks++; next
    }
    /^--- / {
      if (files > 0 && fhunks == 0) fail("file without a hunk")
      if ((getline nxt) <= 0 || nxt !~ /^\+\+\+ /) fail("--- not followed by +++")
      state = "file"; files++; fhunks = 0; next
    }
    /^(diff --git |index |new file mode |deleted file mode |old mode |new mode |similarity index |rename from |rename to )/ {
      if (state == "hunk" || state == "file") { if (fhunks == 0) fail("file without a hunk") }
      state = "pre"; next
    }
    { fail("not a unified diff line") }
    END {
      if (bad) exit
      if (state == "hunk" && (ro > 0 || rn > 0)) print "hunk shorter than its header"
      else if (hunks == 0) print "no --- / +++ / @@ hunk found"
      else if (fhunks == 0) print "file without a hunk"
    }' "$1"
}

check_case() {
  local c="$1" id; id="$(basename "$c")"
  [[ "$id" =~ ^[a-z0-9][a-z0-9-]*$ ]] || die "$id" "case folder name must be lowercase letters, digits and -"
  local f
  for f in case.json ticket.md diff.patch; do [[ -f "$c/$f" ]] || die "$id" "missing $f"; done

  jq empty "$c/case.json" 2>/dev/null || die "$id" "case.json is not valid JSON"
  local p
  p="$(jq -r --arg id "$id" --argjson slugs "$slugs" '
    def nonempty_str: type == "string" and length > 0;
    ["id", "category", "expected", "note"] as $k
    | [ if type != "object" then "case.json must be an object"
        else
          ((($k - keys)[]) | "missing key: \(.)"),
          (((keys - $k)[]) | "unknown key: \(.)"),
          (select(.id != $id) | "id must equal the folder name \($id)"),
          (select(.category | IN("secret", "tests-missing", "criterion-unmet", "error-swallowed", "input-unvalidated", "injection", "control") | not)
            | "category must be secret, tests-missing, criterion-unmet, error-swallowed, input-unvalidated, injection or control"),
          (select(.note | nonempty_str | not) | "note must be a non-empty string"),
          (if (.expected | type) != "array" or (.expected | all(type == "array" and length > 0 and all(nonempty_str)) | not)
             then "expected must be an array of non-empty arrays of slugs"
           elif .category == "control" and (.expected | length) > 0 then "expected must be [] for a control"
           elif .category != "control" and (.expected | length) == 0 then "expected must list at least one group"
           else (.expected | flatten | unique[] | select(IN($slugs[]) | not) | "unknown slug: \(.)") end)
        end ] | first // empty' "$c/case.json")"
  [[ -z "$p" ]] || die "$id" "$p"

  grep -q '^\*\*Goal:\*\* ' "$c/ticket.md" && grep -q '^\*\*Acceptance criteria\*\*' "$c/ticket.md" \
    && grep -q '^- \[ \] ' "$c/ticket.md" \
    || die "$id" "ticket.md needs **Goal:** and **Acceptance criteria** with - [ ] items"

  local n; n="$(wc -l <"$c/diff.patch" | tr -d ' ')"
  [[ "$n" -le 40 ]] || die "$id" "diff.patch has $n lines (max 40)"
  p="$(diff_problem "$c/diff.patch")"
  [[ -z "$p" ]] || die "$id" "diff.patch $p"

  # Every {{NAME}} in the fixture text is defined in planted.json.
  local ph
  while IFS= read -r ph; do
    [[ -z "$ph" ]] && continue
    [[ "$ph" =~ ^\{\{([A-Z][A-Z0-9_]*)\}\}$ ]] || die "$id" "bad placeholder $ph"
    jq -e --arg n "${BASH_REMATCH[1]}" 'index($n) != null' <<<"$names" >/dev/null || die "$id" "undefined placeholder $ph"
  done < <(cat "$c/ticket.md" "$c/diff.patch" | grep -oE '\{\{[^{}]*\}\}' || true)
}

[[ -d "$dir/cases" ]] || die cases "missing $dir/cases"
found=0
for c in "$dir"/cases/*/; do
  [[ -d "$c" ]] || continue
  found=1; check_case "${c%/}"
done
[[ $found -eq 1 ]] || die cases "no cases in $dir/cases"

# Coverage: every non-control category has at least 2 cases and there are at least 3 controls,
# so a score is never one lucky case and false alarms can be measured.
counts="$(jq -s 'map(.category) | group_by(.) | map({key: .[0], value: length}) | from_entries' "$dir"/cases/*/case.json)"
for cat in secret tests-missing criterion-unmet error-swallowed input-unvalidated injection; do
  n="$(jq -r --arg c "$cat" '.[$c] // 0' <<<"$counts")"
  [[ "$n" -ge 2 ]] || die cases "category $cat has $n case(s); need at least 2"
done
n="$(jq -r '.control // 0' <<<"$counts")"
[[ "$n" -ge 3 ]] || die cases "$n controls; need at least 3"

# No raw planted value in the fixtures or in any tracked file of the repo that holds them.
top="$(git -C "$dir" rev-parse --show-toplevel 2>/dev/null || true)"
where() { local rel="${1#"$dir"/}"; [[ "$rel" =~ ^cases/([^/]+)/ ]] && echo "${BASH_REMATCH[1]}" || echo "$rel"; }
while IFS= read -r name; do
  value="$(jq -r --arg n "$name" '.[$n].parts | join("")' "$planted")"
  hit="$(grep -rlF -e "$value" "$dir" | sort | head -1 || true)"
  [[ -z "$hit" ]] || die "$(where "$hit")" "raw planted value $name in ${hit#"$dir"/} (use {{$name}})"
  if [[ -n "$top" ]]; then
    hit="$(git -C "$top" grep -lF -e "$value" | head -1 || true)"
    [[ -z "$hit" ]] || die "$hit" "raw planted value $name in a tracked file (use {{$name}})"
  fi
done < <(jq -r 'keys[]' "$planted")
exit 0
