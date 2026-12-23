#!/usr/bin/env node
// Write the app's CHANGELOG.json — what the version label's hover floaty shows
// (the changelog), built from the repository's own history: one release entry
// per version bump (`version.txt` commit), each listing the commits that
// landed under it, newest first.
//
//   node Scripts/write-changelog.mjs [--out <path>] [--limit <n>]
//
// Output shape (ChangelogStore in the app decodes exactly this):
//   {
//     "generatedAt": "2026-12-26T19:50:00Z",
//     "current": { "version": "0.2.41", "build": "299" },
//     "releases": [
//       { "version": "0.2.41", "build": "299", "date": "2026-12-26",
//         "items": [ { "date": "2026-12-26", "text": "timings window: …" } ] },
//       …
//     ]
//   }
//
// Releases appear newest first; items inside a release are newest first. The
// commits that landed AFTER the newest bump (not built yet) form the first
// entry, labelled with the version.txt now on disk and no build number.
//
// This is a build-time generator (build-app.sh runs it and copies the file into
// Contents/Resources/CHANGELOG.json); running it without git writes an empty
// list so the app still builds.
import { execFileSync } from "node:child_process";
import { existsSync, readFileSync, writeFileSync } from "node:fs";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";

const HERE = dirname(fileURLToPath(import.meta.url));
const APP_DIR = resolve(HERE, "..");
const VERSION_FILE = "skysuit/apps/skysuit-mac/version.txt";
const BUILD_FILE = "skysuit/apps/skysuit-mac/build.txt";

const args = process.argv.slice(2);
let out = join(APP_DIR, "build", "CHANGELOG.json");
let limit = 200;
for (let i = 0; i < args.length; i++) {
  if (args[i] === "--out") out = resolve(args[++i] ?? out);
  else if (args[i] === "--limit") limit = Number(args[++i] ?? limit);
}

function git(cwd, argv) {
  return execFileSync("git", argv, { cwd, encoding: "utf8", stdio: ["ignore", "pipe", "ignore"] });
}

const readOr = (file, fallback) => {
  try {
    return readFileSync(file, "utf8").trim();
  } catch {
    return fallback;
  }
};

/** One commit subject → the changelog line a person can read. */
export function cleanSubject(subject) {
  const raw = String(subject || "");
  // drop the trailing explanation after the em dash: the headline is the first part
  const parts = raw.split(" — ");
  let text = parts[0].trim();
  // a release bump prefix ("skysuit-mac 0.2.41 build 299 …" / "0.2.22: …") is not a change
  text = text.replace(/^skysuit-mac\s+\d+\.\d+\.\d+(?:\s+build\s+\d+)?\s*[:—-]?\s*/i, "");
  text = text.replace(/^\d+\.\d+\.\d+:\s*/, "");
  // a bump commit whose headline WAS the version: its summary after the dash is the change
  if (!text && parts.length > 1) text = parts.slice(1).join(" — ").trim();
  // parentheticals that carry an issue number, never the change itself
  text = text.replace(/\s*\((?:[^()]*?#\d+[^()]*?)\)\s*/gi, " ");
  // a leftover "LOCAL, not pushed" tail
  text = text.replace(/,?\s*LOCAL,?\s*not pushed.*$/i, "");
  text = text.replace(/\s+/g, " ");
  // a parenthetical sat between a word and its colon — put them back together
  text = text.replace(/\s+([:;,.])/g, "$1").trim();
  // bookkeeping bumps are not a change a person reads
  if (/^(the built DMG's build number|build number|version bump)/i.test(text)) return "";
  if (text.length > 180) text = text.slice(0, 179).trimEnd() + "…";
  return text;
}

function main() {
  const nowIso = new Date().toISOString().replace(/\.\d{3}Z$/, "Z");
  let root;
  try {
    root = git(APP_DIR, ["rev-parse", "--show-toplevel"]).trim();
  } catch {
    root = "";
  }
  const current = {
    version: readOr(join(APP_DIR, "version.txt"), ""),
    build: readOr(join(APP_DIR, "build.txt"), ""),
  };
  let releases = [];
  if (root && existsSync(join(root, VERSION_FILE))) {
    // the commits that changed version.txt ARE the release boundaries
    const bumps = new Set(
      git(root, ["log", "--format=%h", "--", VERSION_FILE]).trim().split("\n").filter(Boolean),
    );
    // oldest → newest so each release is one bucket of commits
    const lines = git(root, [
      "log",
      "--first-parent",
      "--reverse",
      "--format=%h%x1f%ad%x1f%s",
      "--date=short",
      "-n",
      String(Math.max(1, limit)),
    ])
      .trim()
      .split("\n")
      .filter(Boolean);
    const commits = lines.map((l) => {
      const [sha, date, subject] = l.split("\x1f");
      return { sha, date, subject, text: cleanSubject(subject), bump: bumps.has(sha) };
    });

    let bucket = [];
    const close = (version, build, date) => {
      const items = bucket
        .filter((c) => c.text)
        .map((c) => ({ date: c.date, text: c.text }))
        .reverse();
      if (items.length || version) releases.push({ version, build, date, items });
      bucket = [];
    };
    for (const c of commits) {
      if (c.bump) {
        // the bump commit carries the version it sets in its subject, else read the tree
        let version = (c.subject.match(/\b(\d+\.\d+\.\d+)\b/) || [])[1] || "";
        if (!version) {
          try {
            version = git(root, ["show", `${c.sha}:${VERSION_FILE}`]).trim();
          } catch {}
        }
        const build = (c.subject.match(/\bbuild\s+(\d+)\b/i) || [])[1] || "";
        bucket.push(c);
        close(version, build, c.date);
      } else {
        bucket.push(c);
      }
    }
    // what landed after the newest bump is the next, not-yet-built release
    const pending = bucket
      .filter((c) => c.text)
      .map((c) => ({ date: c.date, text: c.text }))
      .reverse();
    if (pending.length) {
      releases.push({
        version: current.version || "next",
        build: current.build || "",
        date: pending[0].date,
        items: pending,
      });
    }
    releases.reverse();
    // one version can ship as several builds (a bump commit sets the version, later
    // builds reuse it): fold same-version entries into one, newest build first
    const merged = [];
    for (const r of releases) {
      const prev = merged[merged.length - 1];
      if (prev && prev.version === r.version) {
        prev.items = prev.items.concat(r.items);
        if (!prev.build && r.build) prev.build = r.build;
        if (!prev.date && r.date) prev.date = r.date;
      } else {
        merged.push({ ...r });
      }
    }
    releases = merged;
  }

  const doc = { generatedAt: nowIso, current, releases };
  writeFileSync(out, JSON.stringify(doc, null, 2) + "\n");
  const items = releases.reduce((n, r) => n + r.items.length, 0);
  console.log(
    `wrote ${out}: ${releases.length} release(s), ${items} item(s), current ${current.version} (${current.build})`,
  );
}

if (process.argv[1] && resolve(process.argv[1]) === fileURLToPath(import.meta.url)) main();
