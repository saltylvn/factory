#!/usr/bin/env python3
"""Plan the move of open Linear tickets to GitHub issues (phase 6). Reads a Linear CSV export; writes nothing.

  python3 -I scripts/migrate-linear-csv.py table <export.csv> <ops/projects.tsv> [--skip IDS] [--backlog IDS]   the dry-run list for a human
  python3 -I scripts/migrate-linear-csv.py plan  <export.csv> <ops/projects.tsv> [--skip IDS] [--backlog IDS]   JSON for the apply step

--skip leaves the named open tickets out (they stay in the CSV archive); a name that is not an open ticket is a problem
(a typo must not silently migrate what the user meant to leave).
--backlog migrates the named open tickets in state:backlog whatever their Linear status, so dispatch never picks them up
(the footer says what they were); same rule for a name that is not an open ticket, and a name cannot be in both lists.

One issue per OPEN Linear ticket (Backlog, Todo, In Progress, In Review, Needs Commander). Done, Canceled and
Duplicate tickets stay in the CSV, which is the archive. Each planned issue carries the data model of
playbook/decisions/2026-12-10-github-system-of-record.md: one state: label, one project: label (column 1 of the
registry), an optional priority: label, the milestone title, and blockers between OPEN tickets only (a blocker that is
already done blocks nothing). The `key` is the idempotency key: queue-github-write.sh create puts it in a hidden marker
in the issue body, so running the apply step twice never makes a second issue.

Standard library only; the CSV is data, never code. Exit 0 = plan is clean, 1 = problems (listed) or a file that cannot
be read (one line on stderr, nothing on stdout), 2 = usage.
This is a one-time tool: the Linear removal PR deletes it.
"""
import csv
import json
import re
import sys

OPEN = {
    "Backlog": "state:backlog",
    "Todo": "state:todo",
    "In Progress": "state:in-progress",
    "In Review": "state:in-review",
    "Needs Commander": "state:needs-commander",
}
CLOSED = {"Done", "Canceled", "Duplicate"}
PRIORITY = {"Urgent": "priority:urgent", "High": "priority:high", "Medium": "priority:medium", "Low": "priority:low"}
# Linear labels that something reads or that describe the work. The rest (Planner, Breacher) say who made the
# ticket; the body footer keeps every original label as text.
KEEP = {"agent-ok", "human", "bug", "feature", "improvement", "chore", "ui"}
LABEL_RE = re.compile(r"^[A-Za-z0-9][A-Za-z0-9 ._:/-]{0,49}$")
ID_RE = re.compile(r"^[A-Z]+-[0-9]+$")
CONTROL_RE = re.compile(r"[\x00-\x1f\x7f-\x9f]")   # any control character (Unicode Cc), CR and tab included: the writer refuses them
MAX_TITLE, MAX_BODY, MAX_MILESTONE = 256, 60000, 100


class ReadError(Exception):
    """A file that cannot be read; the message is the one line main prints. Never carries file contents."""


def registry_projects(path):
    names = []
    with open(path, encoding="utf-8") as f:
        for line in f:
            if line.strip() and not line.startswith("#"):
                names.append(line.split("\t")[0])
    return names


def split_ids(cell):
    return [x.strip() for x in (cell or "").split(",") if x.strip()]


def why(e):
    if isinstance(e, UnicodeDecodeError):
        return "not valid UTF-8"
    if isinstance(e, csv.Error):
        return f"not a valid CSV ({e})"
    return e.strerror or type(e).__name__


def build(csv_path, projects_path, skip=(), backlog=()):
    try:
        projects = registry_projects(projects_path)
    except (OSError, UnicodeDecodeError) as e:
        raise ReadError(f"cannot read the project registry: {why(e)}") from None
    try:
        with open(csv_path, newline="", encoding="utf-8-sig") as f:
            rows = list(csv.DictReader(f))
    except (OSError, UnicodeDecodeError, csv.Error) as e:
        raise ReadError(f"cannot read the export: {why(e)}") from None
    problems, skipped, items = [], {}, []
    for r in rows:
        status = r.get("Status", "")
        if status in CLOSED:
            skipped[status] = skipped.get(status, 0) + 1
            continue
        lid = r.get("ID", "")
        if status not in OPEN:
            problems.append(f"{lid or '?'}: unknown status {status!r}")
            continue
        if not ID_RE.match(lid):
            problems.append(f"{lid or '?'}: bad Linear id")
            continue
        items.append(r)
    items.sort(key=lambda r: int(r["ID"].rsplit("-", 1)[1]))
    ids = [r["ID"] for r in items]
    for dup in dict.fromkeys(i for i in ids if ids.count(i) > 1):   # two open rows with one id share a key and would fold into one issue; say it once per id
        problems.append(f"duplicate ticket id {dup}")
    for sid in skip:
        if not any(r["ID"] == sid for r in items):
            problems.append(f"{sid}: --skip names no open ticket")
    for bid in backlog:
        if not any(r["ID"] == bid for r in items):
            problems.append(f"{bid}: --backlog names no open ticket")
        elif bid in skip:
            problems.append(f"{bid}: in both --skip and --backlog")
    if skip:
        skipped["skipped by request"] = sum(1 for r in items if r["ID"] in skip)
        items = [r for r in items if r["ID"] not in skip]
    open_ids = {r["ID"] for r in items}
    plan = []
    for r in items:
        lid = r["ID"]
        project = r.get("Project", "")
        if project not in projects:
            problems.append(f"{lid}: project {project!r} is not a row of ops/projects.tsv")
        title = " ".join((r.get("Title") or "").split())
        if not title or len(title) > MAX_TITLE:
            problems.append(f"{lid}: title is empty or longer than {MAX_TITLE}")
        linear_labels = [x.strip() for x in (r.get("Labels") or "").split(",") if x.strip()]
        deferred = lid in backlog and r["Status"] != "Backlog"
        labels = ["state:backlog" if lid in backlog else OPEN[r["Status"]], f"project:{project}"]
        if r.get("Priority") in PRIORITY:
            labels.append(PRIORITY[r["Priority"]])
        labels += sorted({x.lower() for x in linear_labels if x.lower() in KEEP})
        for lab in labels:
            if not LABEL_RE.match(lab):
                problems.append(f"{lid}: label {lab!r} is not allowed")
        milestone = (r.get("Project Milestone") or "").strip()
        if len(milestone) > MAX_MILESTONE or CONTROL_RE.search(milestone):
            problems.append(f"{lid}: milestone title is too long or has a control character")
        blocked_all = split_ids(r.get("Blocked by"))
        blocked_open = [b for b in blocked_all if b in open_ids and b != lid]   # a ticket cannot block itself: the writer refuses the pair
        footer = ["", "---", f"Migrated from Linear {lid}" + (f" (created {r['Created']})" if r.get("Created") else "")]
        if deferred:
            footer.append(f"Deferred to backlog on migration (was {r['Status']} in Linear)")
        if linear_labels:
            footer.append("Linear labels: " + ", ".join(linear_labels))
        if blocked_all:
            footer.append("Blocked by in Linear: " + ", ".join(blocked_all))
        if r.get("Related to"):
            footer.append("Related to in Linear: " + r["Related to"])
        body = (r.get("Description") or "").rstrip() + "\n" + "\n".join(footer)
        if len(body) > MAX_BODY:
            problems.append(f"{lid}: body is longer than {MAX_BODY}")
        plan.append({"linear_id": lid, "key": f"linear:{lid}", "state": "Backlog" if lid in backlog else r["Status"], "title": title,
                     "body": body, "labels": labels, "milestone": milestone or None,
                     "blocked_by": blocked_open})
    return plan, skipped, problems


def table(plan, skipped, problems):
    out = [f"{len(plan)} open Linear tickets would become GitHub issues (created in Linear order, so GH numbers follow it).",
           "Not migrated (stay in the CSV archive): " + (", ".join(f"{n} {k}" for k, n in sorted(skipped.items())) or "none"),
           ""]
    for p in plan:
        extra = [x for x in p["labels"][2:] if not x.startswith("priority:")]
        prio = next((x.split(":")[1] for x in p["labels"] if x.startswith("priority:")), "-")
        out.append(f"{p['linear_id']:9} {p['state']:15} {p['labels'][1][8:]:11} prio={prio:6} "
                   f"blocks-on={len(p['blocked_by']):<2} {','.join(extra) or '-':22} "
                   f"{p['title'][:70]}")
    ms = sorted({p["milestone"] for p in plan if p["milestone"]})
    out += ["", f"Milestones to create: {', '.join(ms) or 'none'}",
            f"Blocker links to create: {sum(len(p['blocked_by']) for p in plan)}",
            f"Problems: {len(problems)}"] + [f"  - {x}" for x in problems]
    return "\n".join(out)


def id_list(value):
    ids = [x for x in value.split(",") if x]
    return ids if ids and all(ID_RE.match(x) for x in ids) else None


def main(argv):
    opts, rest = {}, argv[4:]
    while rest:
        if rest[0] not in ("--skip", "--backlog") or len(rest) < 2 or rest[0] in opts or id_list(rest[1]) is None:
            print(__doc__.split("\n\n")[0], file=sys.stderr)
            return 2
        opts[rest[0]] = id_list(rest[1])
        rest = rest[2:]
    skip, backlog = opts.get("--skip", []), opts.get("--backlog", [])
    argv = argv[:4]
    if len(argv) != 4 or argv[1] not in ("table", "plan"):
        print(__doc__.split("\n\n")[0], file=sys.stderr)
        return 2
    try:
        plan, skipped, problems = build(argv[2], argv[3], set(skip), set(backlog))
    except ReadError as e:
        print(e, file=sys.stderr)
        return 1
    if argv[1] == "plan":
        if problems:
            for x in problems:
                print(x, file=sys.stderr)
            return 1
        print(json.dumps(plan, ensure_ascii=False))
        return 0
    print(table(plan, skipped, problems))
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
