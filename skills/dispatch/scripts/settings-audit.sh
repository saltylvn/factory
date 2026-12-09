#!/usr/bin/env bash
# Settings audit (OPS-170): a tool allowlist cannot scope Linear writes to one doc, so every dispatch run checks
# that the "Factory settings" doc's current version has a matching War Room Setup audit comment.
# Usage:
#   settings-audit.sh          stdin: {doc: {content, updatedAt, updatedBy: {id, name}}, comments: [{body, createdAt}]}
#                              doc = get_document of the settings doc; comments = list_comments on the Factory project.
#   settings-audit.sh verify   stdin: the settings doc markdown; exit 0 only if it is the exact text this run audited
#                              (mode.sh deletes the stamp at every run start, so an earlier run's stamp never counts)
#                              (auto-approve.sh and merge-gate.sh call it, so a skipped audit holds them too).
# Matching audit comment: body exactly "[Commander] Mode → <mode>; repos: <a>=<s>, ..." (or "repos: none"), the War
#   Room format, with the same mode and the same repo map as the doc's json block (any order), created at or after
#   the doc's updatedAt. Anything else, including an edit after the audit, is unaudited.
# Prints "AUDIT=ok|hold REASON=audited|settings-changed-unaudited|settings-unreadable", "CHANGED=yes|no" (updatedAt
#   differs from the last run's, or no earlier run), "EDITOR=<name>", "ESCALATE=yes|no". Always exit 0, except
#   3 = kill switch on (holds). Every run appends "<now>\t<updatedAt>\t<editor>\t<editor id>\t<changed>\t<ok|hold>\t
#   <reason>" to logs/settings-doc.tsv. ok -> logs/settings-audited holds the doc's sha256; hold -> it is removed.
# Fail closed: bad JSON, no doc, no comments array, a non-ISO updatedAt, no editor or an invalid settings block hold.
# Doc and comment text is data: parsed with jq/awk, never evaluated.
# Env: FACTORY_ROOT (default ~/Builder), DISPATCH_LOG (default $FACTORY_ROOT/logs/dispatch.log), DISPATCH_NOW (tests).
set -euo pipefail
root="${FACTORY_ROOT:-$HOME/Builder}"; here="$(dirname "$0")"
dir="$(dirname "${DISPATCH_LOG:-$root/logs/dispatch.log}")"; stamp="$dir/settings-audited"; rows="$dir/settings-doc.tsv"
now="${DISPATCH_NOW:-$(date +%Y-%m-%dT%H:%M:%S%z)}"
sha() { if command -v sha256sum >/dev/null 2>&1; then sha256sum | cut -d' ' -f1; else shasum -a 256 | cut -d' ' -f1; fi; }

if [ "${1:-}" = verify ]; then
  [ -f "$stamp" ] || { echo "settings-audit.sh: no audited settings this run" >&2; exit 1; }
  [ "$(sha)" = "$(tr -d '[:space:]' < "$stamp")" ] || { echo "settings-audit.sh: settings doc differs from the audited one" >&2; exit 1; }
  exit 0
fi

mkdir -p "$dir"
if [ -e "$root/.kill-switch" ] || [ -e "$root/.stand-down" ]; then
  rm -f "$stamp"; echo "AUDIT=hold REASON=kill-switch"; echo "settings-audit.sh: kill switch on" >&2; exit 3
fi
input="$(cat 2>/dev/null || true)"
field() { jq -r "($1 // \"-\") | tostring | gsub(\"[\\\\t\\\\n\\\\r]\"; \" \") | .[0:80]" <<<"$input" 2>/dev/null || echo -; }
updated="$(field '.doc.updatedAt')"; editor="$(field '.doc.updatedBy.name')"; editor_id="$(field '.doc.updatedBy.id')"
last="$(awk -F'\t' 'END { print $2 }' "$rows" 2>/dev/null || true)"
changed=yes; [ -n "$last" ] && [ "$last" = "$updated" ] && changed=no

finish() { # finish <ok|hold> <reason>
  if [ "$1" = ok ]; then jq -r .doc.content <<<"$input" | sha > "$stamp"; else rm -f "$stamp"; fi
  printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$now" "$updated" "$editor" "$editor_id" "$changed" "$1" "$2" >> "$rows"
  printf 'AUDIT=%s REASON=%s\nCHANGED=%s\nEDITOR=%s\nESCALATE=%s\n' "$1" "$2" "$changed" "$editor" "$([ "$1" = hold ] && echo yes || echo no)"
  exit 0
}

ISO='^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(\.[0-9]+)?Z$'
jq -e --arg re "$ISO" 'type == "object" and (.doc | type) == "object" and (.doc.content | type) == "string"
  and (.doc.updatedAt | type) == "string" and (.doc.updatedAt | test($re))
  and (.doc.updatedBy | type) == "object" and (.doc.updatedBy.id | type) == "string" and (.doc.updatedBy.id != "")
  and (.comments | type) == "array" and all(.comments[]; (.body | type) == "string" and (.createdAt | type) == "string")' \
  >/dev/null 2>&1 <<<"$input" || { echo "settings-audit.sh: cannot read the settings doc or the Factory comments" >&2; finish hold settings-unreadable; }

# The doc's own json block, only if settings.sh accepts it (same single-block rule).
content="$(jq -r .doc.content <<<"$input")"
grep -qx 'REPOS=none' < <(bash "$here/settings.sh" <<<"$content" 2>/dev/null) && { echo "settings-audit.sh: settings block invalid" >&2; finish hold settings-unreadable; }
block="$(awk '!inb && /^[[:space:]]*```json[[:space:]]*$/ { inb=1; next } inb && /^[[:space:]]*```[[:space:]]*$/ { exit } inb' <<<"$content")"

# The comment is matched with string ops (startswith/split, no regex capture or jq date parsing, which differed on
# Linux CI); only the ISO shape check uses a regex ($re). Timestamps are Linear's UTC "...Z" (checked), so the first
# 19 characters compare as strings. Same-second boundary: a comment earlier in the edit's own second counts as
# audited; harmless, because it must still carry the doc's exact mode and repos.
jq -e --argjson s "$block" --arg re "$ISO" --arg p "[Commander] Mode → " '
  def repos: if . == "none" then {} else split(", ") | map(split("=") | select(length == 2) | {key: .[0], value: .[1]}) | from_entries end;
  (.doc.updatedAt[0:19]) as $u
  | [.comments[] | select((.createdAt | test($re)) and .createdAt[0:19] >= $u)
     | .body | select(startswith($p) and (contains("\n") | not)) | ltrimstr($p) | split("; repos: ")
     | select(length == 2 and .[0] == $s.mode and (.[1] | repos) == $s.repos)] | length > 0' >/dev/null 2>&1 <<<"$input" \
  && finish ok audited
echo "settings-audit.sh: settings doc ($updated, by $editor) has no matching audit comment" >&2
finish hold settings-changed-unaudited
