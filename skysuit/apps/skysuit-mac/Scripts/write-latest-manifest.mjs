#!/usr/bin/env node
// Write the over-the-air update manifest (`latest.json`) that the Skysuit app's
// update check reads: https://skysuit.artzi.ai/media/app/latest.json.
//
// The publish step runs this ON the DMG it just copied into skysuit-web's
// `content/media/app/`, beside it:
//
//   node Scripts/write-latest-manifest.mjs \
//     ../skysuit-web/content/media/app/Skysuit-0.2.33.dmg 0.2.33 288 \
//     --notes "one line" \
//     --out ../skysuit-web/content/media/app/latest.json
//
// Fields (UpdateManifest.swift decodes exactly these):
//   version      "0.2.33"
//   build        288            (integer, monotonic — the app compares THIS, never the string)
//   dmg          "/media/app/Skysuit-0.2.33.dmg"   (path on skysuit.artzi.ai, or absolute URL)
//   sha256       lowercase hex of the DMG (the app refuses a mismatch)
//   size         bytes
//   publishedAt  ISO-8601 UTC
//   notes        optional one-liner shown in the update prompt
import { createHash } from "node:crypto";
import { readFileSync, statSync, writeFileSync } from "node:fs";
import { basename, dirname, join } from "node:path";

function usage(code = 1) {
  console.error(
    "usage: write-latest-manifest.mjs <dmg> <version> <build> [--notes <text>] [--out <latest.json>] [--dmg-path <url path>]",
  );
  process.exit(code);
}

const args = process.argv.slice(2);
if (args.length < 3) usage();
const [dmg, version, buildRaw] = args;
const rest = args.slice(3);
let notes = "";
let out = join(dirname(dmg), "latest.json");
let dmgPath = "";
for (let i = 0; i < rest.length; i++) {
  if (rest[i] === "--notes") notes = rest[++i] ?? "";
  else if (rest[i] === "--out") out = rest[++i] ?? usage();
  else if (rest[i] === "--dmg-path") dmgPath = rest[++i] ?? usage();
  else usage();
}
const build = Number(buildRaw);
if (!Number.isInteger(build) || build <= 0) {
  console.error(`build must be a positive integer, got '${buildRaw}'`);
  process.exit(2);
}
if (!/^\d+\.\d+\.\d+$/.test(version)) {
  console.error(`version must be X.Y.Z, got '${version}'`);
  process.exit(2);
}

const bytes = readFileSync(dmg);
const sha256 = createHash("sha256").update(bytes).digest("hex");
const manifest = {
  version,
  build,
  dmg: dmgPath || `/media/app/${basename(dmg)}`,
  sha256,
  size: statSync(dmg).size,
  publishedAt: new Date().toISOString().replace(/\.\d{3}Z$/, "Z"),
  ...(notes ? { notes } : {}),
};
writeFileSync(out, JSON.stringify(manifest, null, 2) + "\n");
console.log(`wrote ${out}: ${manifest.version} (${manifest.build}) ${manifest.sha256.slice(0, 8)}… ${manifest.size} B → ${manifest.dmg}`);
