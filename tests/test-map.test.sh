#!/usr/bin/env bash
# The test map (GH-178): ops/test-map.tsv lists, for every tests/*.test.sh, the paths it covers. `check.sh --changed` runs only the
# tests a change touches, so a test missing from the map would silently never run on a PR. This test fails when a test file under
# tests/ has no row, a row names a test that does not exist, or a row is malformed, and names the test and the row format.
# Usage: bash tests/test-map.test.sh
set -uo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
sel="$here/scripts/affected-tests.sh"
map="$here/ops/test-map.tsv"
tmp="$(mktemp -d "${TMPDIR:-/tmp}/test-map.XXXXXX")"
trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
t() { if "$@"; then pass=$((pass+1)); else echo "  FAIL: ${FUNCNAME[1]:-}: $*"; fail=$((fail+1)); fi; }
has() { case "$1" in *"$2"*) return 0 ;; esac; return 1; }

# Independent of the selector (so a broken selector cannot hide a gap): every test file has a row that starts with its own name.
test_every_test_file_has_a_row() {
  local f n missing=0
  for f in "$here"/tests/*.test.sh; do
    n="tests/$(basename "$f")"
    if ! grep -q "^${n}	" "$map" 2>/dev/null; then
      echo "  MISSING: $n has no row in ops/test-map.tsv."
      printf '    Add a line (a test file, a TAB, a path or glob it covers; one row per path):\n    %s<TAB>%s\n' "$n" "$n"
      echo "    Add more rows for the scripts, skills, agents, ops and playbook paths it reads. When in doubt, cover more."
      missing=1
    fi
  done
  t [ "$missing" -eq 0 ]
}
# The same file the other way round: no row names a test that is gone.
test_no_row_names_a_missing_test() {
  local tf bad=0
  while IFS= read -r tf; do
    [ "$tf" = "-" ] && continue
    [ -f "$here/$tf" ] || { echo "  STALE: ops/test-map.tsv names $tf, which does not exist"; bad=1; }
  done < <(grep -v '^#' "$map" 2>/dev/null | grep -v '^$' | cut -f1 | sort -u)
  t [ "$bad" -eq 0 ]
}
# The selector's own validation (format, own-file row, inert rows) on the real map.
test_selector_accepts_the_real_map() {
  local out rc=0
  out="$(cd "$here" && bash scripts/affected-tests.sh --check-map 2>&1)" || rc=$?
  [ "$rc" -eq 0 ] || printf '%s\n' "$out" | sed 's/^/    /'
  t [ "$rc" -eq 0 ]
}
test_the_map_file_exists_and_has_rows() { t [ -s "$map" ]; t grep -q "^tests/test-map.test.sh	" "$map"; t grep -q "^tests/affected-tests.test.sh	" "$map"; }

# The message a builder sees when they add a test and forget the row (proof the check itself fires).
make_tree() { # make_tree <dir> <test names...>: the real selector, a map with a row for each test except those named in $SKIP
  local d="$1" n; shift; rm -rf "$d"; mkdir -p "$d/scripts" "$d/ops" "$d/tests"; cp "$sel" "$d/scripts/" 2>/dev/null
  : > "$d/ops/test-map.tsv"
  for n in "$@"; do printf '#!/usr/bin/env bash\necho x\n' > "$d/tests/$n.test.sh"; case " ${SKIP:-} " in *" $n "*) ;; *) printf 'tests/%s.test.sh\ttests/%s.test.sh\n' "$n" "$n" >> "$d/ops/test-map.tsv" ;; esac; done
}
test_missing_row_is_reported_with_the_row_format() {
  local d="$tmp/t1" out rc=0
  SKIP="newbie" make_tree "$d" old newbie
  out="$(cd "$d" && bash scripts/affected-tests.sh --check-map 2>&1)" || rc=$?
  t [ "$rc" -eq 1 ]
  t has "$out" "tests/newbie.test.sh"; t has "$out" "ops/test-map.tsv"
  t has "$out" "<test file><TAB><path or glob it covers>"; t has "$out" "tests/newbie.test.sh<TAB>tests/newbie.test.sh"
  case "$out" in *"tests/old.test.sh"*) t false ;; *) t true ;; esac     # only the missing one is named
}
test_stale_row_is_reported() {
  local d="$tmp/t2" out rc=0
  make_tree "$d" old; printf 'tests/gone.test.sh\tlib/\n' >> "$d/ops/test-map.tsv"
  out="$(cd "$d" && bash scripts/affected-tests.sh --check-map 2>&1)" || rc=$?
  t [ "$rc" -eq 1 ]; t has "$out" "tests/gone.test.sh"; t has "$out" "does not exist"
}

# A row is only as good as the paths it names: a test that reads a file through $here/<path> must have a row that covers that path, or
# `check.sh --changed` would skip the test when only that file changes (Sentinel found two such gaps by hand in GH-178 round 1).
# unmapped_reads <repo root>: prints "<test>: <path>" for each path a test reads through $here that exists and that none of ITS rows covers.
# A folder is covered by a row for the folder or for anything under it.
unmapped_reads() {
  local root="$1" f n m g rows covered
  for f in "$root"/tests/*.test.sh; do
    [ -f "$f" ] || continue
    n="tests/$(basename "$f")"
    rows="$(awk -F'\t' -v n="$n" '$1 == n { print $2 }' "$root/ops/test-map.tsv" 2>/dev/null)"
    while IFS= read -r m; do
      while [[ "$m" == *[./-] ]]; do m="${m%?}"; done
      [ -n "$m" ] && [ -e "$root/$m" ] || continue
      covered=0
      while IFS= read -r g; do
        [ -n "$g" ] || continue
        [[ "$g" == */ ]] && g="${g}*"
        if [ -d "$root/$m" ]; then
          # shellcheck disable=SC2053  # unquoted on purpose: $g is a glob
          if [[ "$m/x" == $g || "$g" == "$m"/* ]]; then covered=1; break; fi
        else
          # shellcheck disable=SC2053
          if [[ "$m" == $g ]]; then covered=1; break; fi
        fi
      done <<<"$rows"
      [ "$covered" -eq 1 ] || printf '%s: %s\n' "$n" "$m"
    done < <(grep -oE '[$]\{?here\}?"?/[A-Za-z0-9_][A-Za-z0-9_./-]*' "$f" 2>/dev/null | sed -e 's#^[^/]*/##' | sort -u)
  done
}
test_every_path_a_test_reads_is_covered_by_its_rows() {
  local out; out="$(unmapped_reads "$here")"
  [ -z "$out" ] || { echo "  UNMAPPED (add a row <test><TAB><path> to ops/test-map.tsv for each):"; printf '%s\n' "$out" | sed 's/^/    /'; }
  t [ -z "$out" ]
}
test_the_read_scan_fires_on_a_gap_and_accepts_the_fix() {
  local d="$tmp/t3" out
  rm -rf "$d"; mkdir -p "$d/tests" "$d/ops" "$d/skills/x/scripts"; : > "$d/skills/x/SKILL.md"; : > "$d/skills/x/scripts/a.sh"
  printf '#!/usr/bin/env bash\ngrep -q x "$here/skills/x/SKILL.md"; ls "$here"/skills/x/scripts\n' > "$d/tests/a.test.sh"
  printf 'tests/a.test.sh\ttests/a.test.sh\n' > "$d/ops/test-map.tsv"
  out="$(unmapped_reads "$d")"
  t has "$out" "tests/a.test.sh: skills/x/SKILL.md"; t has "$out" "tests/a.test.sh: skills/x/scripts"
  printf 'tests/a.test.sh\tskills/x/SKILL.md\n' >> "$d/ops/test-map.tsv"
  out="$(unmapped_reads "$d")"; has "$out" "SKILL.md" && t false || t true      # the file row fixes the file
  t has "$out" "skills/x/scripts"                                                 # not the folder
  printf 'tests/a.test.sh\tskills/x/scripts/\n' >> "$d/ops/test-map.tsv"
  t [ -z "$(unmapped_reads "$d")" ]
  # another test's rows do not count: the rows must be the reading test's own
  printf '#!/usr/bin/env bash\ntrue\n' > "$d/tests/b.test.sh"; printf 'tests/b.test.sh\tskills/x/\n' >> "$d/ops/test-map.tsv"
  t [ -z "$(unmapped_reads "$d")" ]
  printf '#!/usr/bin/env bash\ncat "$here/skills/x/SKILL.md"\n' > "$d/tests/c.test.sh"; printf 'tests/c.test.sh\ttests/c.test.sh\n' >> "$d/ops/test-map.tsv"
  t has "$(unmapped_reads "$d")" "tests/c.test.sh: skills/x/SKILL.md"
}

for f in $(declare -F | awk '/ test_/{print $3}'); do "$f"; done
echo "test-map: $pass passed, $fail failed"; [ "$fail" -eq 0 ]
