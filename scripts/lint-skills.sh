#!/usr/bin/env bash
# Lints skills/*/SKILL.md and agents/*.md (agents/ is the skills dir's sibling).
# 1. Agent Skills spec (agentskills.io/specification): strict-YAML frontmatter (via
#    lint-frontmatter.sh); name (1-64, a-z 0-9 single hyphens, matches its folder) and description
#    (1-1024) required; compatibility 1-500; metadata a map of strings; body under 500 lines
#    (warning from 400); keys limited to the spec's plus documented Claude Code extensions; every
#    file the skill links to or runs exists. Agents: name and description.
# 2. Factory conventions for Special Ops skills: each declares how it uses Linear (and names its
#    agent with 'agent-name:', not the old 'call-sign:'), every skill that writes to Linear follows
#    playbook/patterns/agent-comms.md, and Sentinel tags findings from review-categories.md.
# Needs bash, jq and ruby (Psych, to read frontmatter values; preinstalled on macOS and GitHub's
# Ubuntu runners). Usage: lint-skills.sh [skills-dir]   Exit: 0 ok (warnings allowed) · 1 violations · 2 bad input
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
dir="${1:-$here/../skills}"
[[ -d "$dir" ]] || { echo "skills dir not found: $dir" >&2; exit 2; }
dir="$(cd "$dir" && pwd)"; root="$(dirname "$dir")"
for bin in jq ruby; do command -v "$bin" >/dev/null 2>&1 || { echo "lint-skills.sh needs $bin on PATH" >&2; exit 2; }; done
fail=0
shopt -s nullglob

# Strict YAML (and missing or unclosed frontmatter) for skills and agents: one parser path.
set +e; bash "$here/lint-frontmatter.sh" "$root"; rc=$?; set -e
case "$rc" in 0) ;; 1) fail=1 ;; *) exit 2 ;; esac

# frontmatter_json <file>: the frontmatter as a JSON object. Fails when there is none or it does
# not parse; lint-frontmatter.sh above has already reported that file, so skip it quietly here.
frontmatter_json() {
  local fm
  fm="$(awk 'NR==1 { if ($0 != "---") exit 3; next } $0 == "---" { closed=1; exit } { print } END { if (!closed) exit 4 }' "$1")" || return 1
  printf '%s\n' "$fm" | ruby -ryaml -rjson -e 'd = YAML.safe_load($stdin.read); exit 1 unless d.is_a?(Hash); puts JSON.generate(d)' 2>/dev/null
}

# Spec keys, then documented Claude Code extensions (code.claude.com/docs/en/skills, frontmatter reference).
allowed='["name","description","license","compatibility","metadata","allowed-tools",
  "when_to_use","argument-hint","arguments","disable-model-invocation","user-invocable",
  "disallowed-tools","model","effort","context","agent","background","hooks","paths","shell"]'
skill_rules="$(cat <<'JQ'
  def str: type == "string";
  def trimmed: gsub("^\\s+|\\s+$"; "");
  (keys[] | select(. as $k | $allowed | any(. == $k) | not)
    | "unknown frontmatter key '\(.)' (allowed: the spec keys or a documented Claude Code extension)"),
  (if has("name") | not then "missing name"
   elif (.name | str | not) then "name must be a string"
   else .name as $n
     | (if ($n | length) < 1 or ($n | length) > 64 then "name is \($n | length) characters (spec: 1-64)" else empty end),
       (if ($n | test("^[a-z0-9]+(-[a-z0-9]+)*$") | not)
        then "name '\($n)' must be lowercase letters, digits and single hyphens, not starting or ending with one" else empty end),
       (if $n != $folder then "name '\($n)' does not match its folder '\($folder)'" else empty end)
   end),
  (if has("description") | not then "missing description"
   elif (.description | str | not) then "description must be a string"
   elif (.description | trimmed | length) == 0 then "description is empty"
   elif (.description | length) > 1024 then "description is \(.description | length) characters (spec: max 1024)"
   else empty end),
  (if has("compatibility") | not then empty
   elif (.compatibility | str | not) then "compatibility must be a string"
   elif (.compatibility | length) < 1 or (.compatibility | length) > 500
   then "compatibility is \(.compatibility | length) characters (spec: 1-500)"
   else empty end),
  (if has("metadata") | not then empty
   elif (.metadata | type) != "object" then "metadata must be a map of string keys to string values"
   else .metadata | to_entries[] | select(.value | str | not) | "metadata.\(.key) must be a string (quote it)"
   end)
JQ
)"
agent_rules="$(cat <<'JQ'
  (if (.name | type) != "string" or (.name | gsub("\\s"; "") | length) == 0 then "missing name" else empty end),
  (if (.description | type) != "string" or (.description | gsub("\\s"; "") | length) == 0 then "missing description" else empty end)
JQ
)"

# refs <skill-file>: path references to check, one per line, as "<resolved>\t<as written>".
#  ~/Builder/(skills|playbook|toolbox|agents|ops|scripts)/…  -> repo root
#  skills/… playbook/… toolbox/… agents/… (bare)            -> repo root
#  scripts/… references/… assets/… (bare) and [text](link)   -> the skill's folder
# Runtime and gitignored paths (~/Builder/projects, logs/, ~/.config) are not checked; a
# <placeholder> cuts the path there, so only the part before it is checked.
# shellcheck disable=SC2088  # '~/Builder/' is matched as literal text in the skill, never expanded
refs() {
  local f="$1" sdir; sdir="$(dirname "$1")"
  { grep -oE '~/Builder/(skills|playbook|toolbox|agents|ops|scripts)/[A-Za-z0-9_./-]*' "$f" || true; } \
    | while IFS= read -r p; do printf '%s\t%s\n' "$root/${p#\~/Builder/}" "$p"; done
  { grep -oE '(^|[^A-Za-z0-9_./~-])(skills|playbook|toolbox|agents)/[A-Za-z0-9_./-]+' "$f" || true; } \
    | sed -E 's/^[^a-z]//' | while IFS= read -r p; do printf '%s\t%s\n' "$root/$p" "$p"; done
  { grep -oE '(^|[^A-Za-z0-9_./~-])(scripts|references|assets)/[A-Za-z0-9_./-]+' "$f" || true; } \
    | sed -E 's/^[^a-z]//' | while IFS= read -r p; do printf '%s\t%s\n' "$sdir/$p" "$p"; done
  { grep -oE '\]\([^)[:space:]]+\)' "$f" || true; } | sed -E 's/^\]\(//; s/\)$//; s/#.*//' \
    | while IFS= read -r p; do
        case "$p" in ''|*://*|mailto:*|/*) continue ;; "~/Builder/"*) printf '%s\t%s\n' "$root/${p#\~/Builder/}" "$p" ;;
          "~"*) continue ;; *) printf '%s\t%s\n' "$sdir/$p" "$p" ;; esac
      done
}

for f in "$dir"/*/SKILL.md; do
  rel="${f#"$root"/}"; folder="$(basename "$(dirname "$f")")"
  if json="$(frontmatter_json "$f")"; then
    while IFS= read -r msg; do echo "  $rel: $msg"; fail=1; done \
      < <(jq -r --arg folder "$folder" --argjson allowed "$allowed" "$skill_rules" <<<"$json")
  fi
  body="$(awk 'NR == 1 && $0 == "---" { fm = 1; next } fm && $0 == "---" { fm = 0; next } !fm { n++ } END { print n + 0 }' "$f")"
  if (( body >= 500 )); then
    echo "  $rel: body is $body lines (spec: keep under 500; move detail to references/)"; fail=1
  elif (( body >= 400 )); then
    echo "  warning: $rel: body is $body lines (spec limit 500; consider references/)"
  fi
  while IFS=$'\t' read -r path written; do
    while [[ "$written" == *. ]]; do written="${written%.}"; path="${path%.}"; done
    [[ -e "$path" ]] || { echo "  $rel: references missing file $written"; fail=1; }
  done < <(refs "$f" | sort -u)
done

for f in "$root"/agents/*.md; do
  [[ "$(basename "$f")" == README.md ]] && continue
  rel="${f#"$root"/}"
  json="$(frontmatter_json "$f")" || continue
  while IFS= read -r msg; do echo "  $rel: $msg"; fail=1; done < <(jq -r "$agent_rules" <<<"$json")
done

# Factory conventions (Special Ops skills only).
for f in "$dir"/*/SKILL.md; do
  grep -q '^  team: special-ops' "$f" || continue
  if grep -q '^  call-sign:' "$f"; then echo "  metadata key 'call-sign:' was renamed to 'agent-name:': $f"; fail=1; fi
  mode="$(sed -n 's/^  linear: *//p' "$f" | head -1)"
  case "$mode" in
    read|none) ;;
    write) grep -q 'agent-comms\.md' "$f" || { echo "  writes to Linear without agent-comms.md: $f"; fail=1; } ;;
    *) echo "  missing or bad 'linear: read|write|none' in metadata: $f"; fail=1 ;;
  esac
done
# Sentinel tags every finding from the fixed list, so findings.sh can count repeats.
s="$dir/sentinel/SKILL.md"
if [[ -e "$s" ]] && ! grep -q 'review-categories\.md' "$s"; then
  echo "  Sentinel does not reference review-categories.md: $s"; fail=1
fi
exit "$fail"
