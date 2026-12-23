# plugins/notion — a Notion tool plugin whose shape, store and logic belong to the agent

A `kind: "tool"` plugin (family `remember`) — a THIN Notion client, not a fixed
record book — the "shape · store · logic" rule: a tool the agent can amend to work
differently, not a dry tool limited to the way one job needs it.

## The three layers

- **SHAPE — read from Notion, never hard-coded.** Every call fetches
  `GET /v1/databases/<id>` and works from that live schema: property names,
  types, select options, which fields are writable. A field or a select option
  added in Notion — or by a write — is usable on the next call with no code
  change. A select option that does not exist yet is created in Notion.
- **STORE — the spec the agent may amend.** `<data>/notion.json` is
  `{ token, database, spec }`; `spec` holds the agent's own vocabulary:
  `aliases` (`{"where": "Location"}`), `defaults` (`{"Status": "unsorted"}`) and
  `conventions` (free text). `notion.spec` reads and amends it in conversation
  (`patch` / `set` / `reset`); a database id is validated against Notion and
  aliases/defaults are resolved to real fields before they are saved.
- **LOGIC — a plain file on the agent's own disk.** This module
  (`~/.skysuit/plugins/notion/index.mjs`, plain JS, node builtins only) is the
  logic. `notion.request` reaches any Notion API endpoint with the token
  attached, so the fixed verbs are never the limit; `notion.logic` reads the
  source and replaces it (`set` is import-checked in a copy first, the current
  file is kept as `index.bak-<ms>.mjs`; `revert` restores the newest backup).
  The host imports plugin code at start, so an amended module is live after the
  next Skysuit/host restart.

## Tools

| tool | what it does |
|---|---|
| `notion.schema` | the database's live shape (fields · types · options · writable) + the current spec |
| `notion.query` | read rows: `query` text fragment, equality filters on any field (or a `filter` object), `limit` |
| `notion.create` | add ONE row from any schema fields; a `files` field takes a local image path (uploaded) or an http(s) URL; spec defaults fill what is missing |
| `notion.update` | change fields of ONE row found by page id, item id or title |
| `notion.spec` | read / amend the store spec (database · aliases · defaults · conventions) |
| `notion.request` | the escape hatch — any Notion API method/path/body, token attached, raw JSON back |
| `notion.logic` | read / replace / revert this plugin's own source (import-checked, previous kept) |

A files property uploads a local image through the Notion File Upload API
(`Notion-Version: 2025-09-03`: `POST /v1/file_uploads` → `…/send` multipart →
`{type:"file_upload", file_upload:{id}}`); the rest uses `2022-06-28`.

## Settings

First file that exists, JSON `{ "token": "ntn_…", "database": "<id>", "spec": {…} }`:

1. `options.configPath` (tests)
2. `$SKYSUIT_NOTION_CONFIG`
3. `<data>/notion.json` (normally `~/.skysuit/data/notion.json`)
4. `~/.skysuit/data/notion.json` (also `~/.skysuit/config/notion.json`)

Then `$NOTION_TOKEN` / `$NOTION_DATABASE` for the values alone. No token ⇒ a
named refusal that says where to put the file. The database must be shared with
the integration the token belongs to.

## Enabling it

Add `"notion"` to `plugins.enabled` in `skysuit.config.json` (the plugin is
discovered by manifest without being imported, and its tools are not offered to
the agent until enabled). A user install can also live at `~/.skysuit/plugins/notion/`
(same shape as this directory) — the host loads the user plugins dir after the
bundle's, and a plugin id loaded from the user dir replaces its bundled copy
(ToolRegistry, `skysuit/packages/agent/src/plugin.ts`), so the agent's own
amended copy wins over the shipped one.
