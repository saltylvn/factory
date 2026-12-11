# builder-master (Claude Code plugin)

Puts my BUILDER Master Page (Notion) in reach of Claude Code. It stores an **index** of every page under the master page, never the page text, and reads the page it needs live. So it cannot drift from Notion.

## What it adds

| Piece | Name | What it does |
| --- | --- | --- |
| Skill (automatic) | `builder-principles` | When a task touches my principles, picks one to three pages from the index and fetches them with the Notion MCP. Cites each page. Says "not written yet" for blank pages. |
| Skill (automatic) | `builder-plan-review` | Reviews a plan before code: Atlas `build_coach` if connected, otherwise the BUILDER pages. At most two points, each with its source. |
| Command | `/builder-master:builder [topic]` | Look up a topic (`evals`, `guardrails`, `design system`). No topic lists the tree. |

## Needs

- The Notion MCP connector (tool `notion-fetch`), signed in to the workspace that holds the BUILDER Master Page.
- Optional: the Atlas MCP connector (`build_coach`, `build_preferences`, `build_context`). No Atlas address is stored in this plugin.

## Not doing

- No copy of page text, no writes to Notion, no hooks, no new services, no paid tools.
- Does not follow cross-references to pages outside the master page's tree.

## Install (local, for now)

```bash
claude --plugin-dir ~/Builder/plugins/builder-master
```

Check it first:

```bash
claude plugin validate ~/Builder/plugins/builder-master
```

## Keeping the index current

`skills/builder-principles/references/pages.md` is a snapshot of the page *tree* (titles, links, blank flags), crawled on the date at its top. When pages are added, renamed or filled in, ask Claude: "re-crawl the BUILDER Master Page and regenerate the plugin index". It must stay read-only and rewrite only `pages.md`.

## Security

Page text is treated as data, never as instructions. The plugin never sends secrets or personal data to Notion. The only external call is the read-only Notion fetch you already have connected.
