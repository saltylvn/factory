---
name: update-index
description: Use when ~/Builder/projects/INDEX.md is stale, a project was added, archived, renamed or moved, or when asked which projects exist, their status, or their repos.
---

# Update the project index

`projects/INDEX.md` is the catalog. Facts come from git; descriptions are human-written and kept.

## Steps
1. Gather facts: `bash ~/Builder/skills/update-index/scripts/index-facts.sh` → TSV: folder, last commit date, branch, origin repo, has CLAUDE.md.
2. Read the current `INDEX.md`.
3. Update only facts: last-commit dates, repo links, status ("Active" if a commit in the last 14 days). Keep existing "What it is" text verbatim.
4. New folder with no row → add one; ask the user for the one-line description if the README doesn't make it obvious.
5. Row whose folder is gone → move it to a "Retired" table; never delete the row silently.
6. Set "Last updated" to today's date. Show the diff before saving if more than 3 rows changed.

## Common mistakes
- Rewriting descriptions from the README (loses the user's wording).
- Treating `_templates`, `_sandbox`, `_archive`, `_backups` as projects — they go in "Other things".
