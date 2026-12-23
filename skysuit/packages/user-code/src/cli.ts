#!/usr/bin/env node
/**
 * skysuit-code — the CLI for user-created code.
 *
 *   yarn code list
 *   yarn code show <id>
 *   yarn code add <dir> [--id <id>] [--kind component|tool|model|driver|skin] [--entry ./index.mjs] [--author <who>] [--description "…"]
 *   yarn code trust <id> [--by <who>]
 *   yarn code distrust <id>
 *   yarn code remove <id>
 *   yarn code export <file> [id…]
 *   yarn code import <file>
 *
 * Global flags: --root <dir> (config + data), --store <dir> (override the store dir), --json (raw output).
 */
import { existsSync, readFileSync, readdirSync, statSync } from "node:fs";
import { basename, join, resolve } from "node:path";
import { parseArgs } from "node:util";
import {
  USER_CODE_KINDS,
  USER_CODE_MANIFEST,
  UserCodeStore,
  importBundle,
  isUserCodeKind,
  makeBundle,
  readBundleFile,
  userCodeDirectory,
  writeBundleFile,
  type UserCodeKind,
} from "./index.js";

const USAGE = `skysuit-code — user-created code: store + trust + portable bundle

usage: yarn code <verb> [args] [--root <dir>] [--store <dir>] [--json]

verbs:
  list                                  every item (id · kind · trust · sha prefix)
  show <id>                             the manifest + file list
  add <dir> [--id <id>] [--kind K] [--entry ./index.mjs] [--author <who>] [--description "…"]
                                        add/replace an item from a directory of files
  trust <id> [--by <who>]               trust the item's CURRENT bytes
  distrust <id>                         withdraw trust
  remove <id>                           delete the item (and its trust record)
  export <file> [id…]                   write one portable bundle (skysuit.user-code/1)
  import <file>                         verify + land a bundle into the store, UNTRUSTED

kinds: ${USER_CODE_KINDS.join(" · ")}
store: <root>/<directories.data>/user-code (default <root>/data/user-code)
`;

function readSourceDir(dir: string): Record<string, string> {
  const files: Record<string, string> = {};
  const walk = (rel: string): void => {
    for (const entry of readdirSync(rel ? join(dir, rel) : dir, { withFileTypes: true })) {
      const path = rel ? `${rel}/${entry.name}` : entry.name;
      if (entry.isDirectory()) walk(path);
      else if (entry.isFile() && path !== USER_CODE_MANIFEST) files[path] = readFileSync(join(dir, path), "utf8");
    }
  };
  walk("");
  return files;
}

async function main(argv: string[]): Promise<number> {
  const { values, positionals } = parseArgs({
    args: argv,
    allowPositionals: true,
    options: {
      root: { type: "string" },
      store: { type: "string" },
      json: { type: "boolean", default: false },
      id: { type: "string" },
      kind: { type: "string" },
      entry: { type: "string" },
      author: { type: "string" },
      description: { type: "string" },
      by: { type: "string" },
      help: { type: "boolean", short: "h", default: false },
    },
  });

  const verb = positionals[0];
  if (!verb || values.help) {
    console.log(USAGE);
    return values.help ? 0 : 2;
  }

  const root = values.root ?? process.cwd();
  const store = new UserCodeStore(values.store ?? userCodeDirectory(root));
  const print = (raw: unknown, line: string): void => {
    console.log(values.json ? JSON.stringify(raw, null, 2) : line);
  };

  try {
    switch (verb) {
      case "list": {
        const items = store.list().map((m) => ({
          id: m.id,
          kind: m.kind,
          trust: store.trustState(m.id),
          sha256: m.sha256,
          author: m.author ?? null,
          description: m.description ?? null,
        }));
        print(items, items.length ? items.map((i) => `${i.id} · ${i.kind} · ${i.trust} · ${i.sha256.slice(0, 8)}${i.description ? ` · ${i.description}` : ""}`).join("\n") : `no user-code items in ${store.dir}`);
        return 0;
      }
      case "show": {
        const id = positionals[1];
        if (!id) {
          console.error("usage: yarn code show <id>");
          return 2;
        }
        const item = store.read(id);
        print({ ...item, trust: store.trustState(id) }, `${JSON.stringify(item.manifest, null, 2)}\nfolder: ${join(store.dir, id)}\ntrust:  ${store.trustState(id)}\nfiles:  ${Object.keys(item.files).join(", ")}`);
        return 0;
      }
      case "add": {
        const dir = positionals[1];
        if (!dir) {
          console.error("usage: yarn code add <dir>");
          return 2;
        }
        const abs = resolve(dir);
        if (!existsSync(abs) || !statSync(abs).isDirectory()) {
          console.error(`not a directory: ${abs}`);
          return 2;
        }
        let manifest: Partial<{ id: string; kind: string; entry: string; description: string; author: string }> = {};
        const metaFile = join(abs, USER_CODE_MANIFEST);
        if (existsSync(metaFile)) manifest = JSON.parse(readFileSync(metaFile, "utf8")) as typeof manifest;
        const id = values.id ?? manifest.id ?? basename(abs);
        const kind = values.kind ?? manifest.kind;
        if (!isUserCodeKind(kind)) {
          console.error(`kind must be ${USER_CODE_KINDS.join(" | ")} (pass --kind, or put it in ${USER_CODE_MANIFEST})`);
          return 2;
        }
        const written = store.put({
          id,
          kind: kind as UserCodeKind,
          entry: values.entry ?? manifest.entry ?? (existsSync(join(abs, "index.mjs")) ? "./index.mjs" : undefined),
          description: values.description ?? manifest.description,
          author: values.author ?? manifest.author,
          files: readSourceDir(abs),
        });
        print(written, `added ${written.id} · ${written.kind} · ${written.sha256.slice(0, 8)} (untrusted — yarn code trust ${written.id})`);
        return 0;
      }
      case "trust": {
        const id = positionals[1];
        if (!id) {
          console.error("usage: yarn code trust <id>");
          return 2;
        }
        const record = store.trust(id, values.by ?? "user");
        print({ id, ...record }, `trusted ${id} · ${record.sha256.slice(0, 8)} (by ${record.by})`);
        return 0;
      }
      case "distrust": {
        const id = positionals[1];
        if (!id) {
          console.error("usage: yarn code distrust <id>");
          return 2;
        }
        const had = store.distrust(id);
        print({ id, had }, had ? `distrusted ${id}` : `${id} had no trust record`);
        return 0;
      }
      case "remove": {
        const id = positionals[1];
        if (!id) {
          console.error("usage: yarn code remove <id>");
          return 2;
        }
        const existed = store.remove(id);
        print({ id, existed }, existed ? `removed ${id}` : `no item '${id}' in ${store.dir}`);
        return existed ? 0 : 1;
      }
      case "export": {
        const file = positionals[1];
        if (!file) {
          console.error("usage: yarn code export <file> [id…]");
          return 2;
        }
        const ids = positionals.slice(2);
        const bundle = makeBundle(store, ids.length ? ids : undefined);
        const out = resolve(file);
        writeBundleFile(out, bundle);
        print(
          { file: out, format: bundle.format, ids: bundle.items.map((i) => i.id) },
          `exported ${bundle.items.length} item(s) → ${out} (${bundle.format})`,
        );
        return 0;
      }
      case "import": {
        const file = positionals[1];
        if (!file) {
          console.error("usage: yarn code import <file>");
          return 2;
        }
        const result = importBundle(store, readBundleFile(resolve(file)));
        print(result, `imported ${result.imported.length} · replaced ${result.replaced.length} · refused ${result.refused.length}${result.refused.length ? `\n${result.refused.map((r) => `  refused ${r.id}: ${r.reason}`).join("\n")}` : ""}\n(every imported item is UNTRUSTED — yarn code trust <id>)`);
        return result.refused.length ? 1 : 0;
      }
      default:
        console.error(`unknown verb '${verb}'\n\n${USAGE}`);
        return 2;
    }
  } catch (error) {
    console.error(error instanceof Error ? error.message : String(error));
    return 1;
  }
}

main(process.argv.slice(2)).then((code) => process.exit(code));
