# User-created code — store, transport, trust

User-created code is code a user or the agent defines while using the suit: additional
components, tools, models, drivers and skins, with a store, a portable transport and a trust
gate (`@skysuit/user-code`, the `yarn code` CLI).

The shipped half is `plugins/` — the repo's static plugin spots (driver · model · tool) plus
`skins/`. The **runtime half** is what a user or the agent defines while using the suit.

## The item

One directory per item under the store, with the same manifest idea as `plugin.json`:

```
<data>/user-code/<id>/code.json     { id, kind, entry, description, author, createdAt, updatedAt, sha256 }
<data>/user-code/<id>/index.mjs     the entry (plain JS/TS text — or, for a component, a spec file)
<data>/user-code/trust.json         { trusted: { <id>: { sha256, by, at } } }
```

- `kind` — one of the four plugin spots plus `component`: `component | tool | model | driver | skin`.
- `entry` — a path inside the item (default `./index.mjs`); a declarative `component` may name its
  own `spec.json`.
- `id` — lowercase `[a-z0-9-]`, ≤64 chars.
- `sha256` — the **content identity**: sha256 over the item's files (sorted paths, length-prefixed).
  It is recomputed from the files whenever the item is read — a hand edit outside `put()` reads as
  a new digest.
- The store lives in the suit's **data dir**: `<root>/<directories.data>/user-code`
  (`<root>/data/user-code` by default). It is per-suit runtime state, not repo content.
  `userCodeDirectory(root)` resolves it from the config.

## The trust gate

**Trust is bound to the bytes, not the name.**

- An item that arrives (a bundle, a file the agent wrote) is **untrusted**.
- `store.trust(id)` records the sha256 of the item's *current* files.
- `store.trustState(id)` → `trusted` (record matches the current bytes) · `untrusted` (no record) ·
  `changed` (record exists but the bytes moved) · `missing`.
- `store.requireTrusted(id)` is **the one gate a loader calls** before importing an entry; it
  refuses with the verb that fixes it: `user-code '<id>' is not loadable — it is not trusted;
  run: yarn code trust <id>`.
- Editing any file in the store invalidates the record → `changed` → refuse until re-trusted.

## The transport

**One portable bundle file** — `skysuit.user-code/1`, a single JSON document:

```json
{ "format": "skysuit.user-code/1", "exportedAt": "…",
  "items": [ { "id": "…", "kind": "component", "entry": "./spec.json",
               "author": "…", "createdAt": "…", "updatedAt": "…",
               "sha256": "…", "files": { "spec.json": "…" } } ] }
```

- `makeBundle(store, ids?)` / `yarn code export <file> [id…]` — write the bundle.
- `importBundle(store, bundle)` / `yarn code import <file>` — recomputes each item's sha256 from
  its files and refuses a mismatch **by name** (`sha256 mismatch — the code changed after
  export`), landing the rest. Every landed item stays **untrusted**: trust never transports.
- The bundle is a file, so the transport is the file' s road — a chat, git, AirDrop, a device sync,
  and (later) a wire message with the same body.

## CLI

```
yarn code list
yarn code show <id>
yarn code add <dir> [--id <id>] [--kind K] [--entry ./index.mjs] [--author <who>] [--description "…"]
yarn code trust <id> [--by <who>]
yarn code distrust <id>
yarn code remove <id>
yarn code export <file> [id…]
yarn code import <file>
```

Global flags: `--root <dir>` (config + data) · `--store <dir>` (override the store dir) · `--json`.

`add <dir>` reads a directory of text files; a `code.json` inside supplies the defaults
(`id`/`kind`/`entry`/`author`/`description`), CLI flags override.

## What is built

- `skysuit/packages/user-code` — `UserCodeStore` (`list` · `read` · `put` · `remove` · `trustState` ·
  `trust` · `distrust` · `requireTrusted`), `makeBundle` / `importBundle` /
  `writeBundleFile` / `readBundleFile`, `userCodeDirectory`.
- `skysuit/packages/user-code/src/cli.ts` — the `yarn code` CLI.
- `skysuit/packages/user-code/src/user-code.test.ts` — 9 tests.
- Proof through the CLI (`yarn code`), 12/12 checks (add → list untrusted → trust → edit → changed → re-trust → export → import untrusted → tampered
  bundle refused by name → remove clears the trust record).

## Known gaps

- **No loader calls the gate yet**: the plugin registries (`DriverRegistry`, `ModelRegistry`,
  `ToolRegistry`) and the Swift app's `Skins.loadDir` read `plugins/` / `skins/`; wiring the store
  into a caller (e.g. `ToolRegistry.loadDir` also scanning the store, `requireTrusted` first) is
  the next leg — and it touches the in-process host seam (not built).
- **No wire action yet**: `WireServer.swift` has no `code.*` method — the bundle can ride the wire
  later with the same JSON shape.
- **Who trusts?** The gate records `by`; a user-facing "trust this item" UI (a menu item or a
  drawer prompt on a `component` annotation) is not built.
- **Binary files**: files are text (UTF-8). A binary asset (a PNG) would need a base64 encoding in
  the bundle.
- **Sync across devices**: the bundle is the unit; no shared store or remote sync is built.
