#!/usr/bin/env node
/**
 * skysuit-voiceprint — enroll / score / inspect the wearer's voiceprint.
 *
 *   yarn voiceprint enroll <audio files...> [--name <name>] [--threshold x] [--append]
 *   yarn voiceprint score <audio files...>
 *   yarn voiceprint info
 *
 * Global: --root <dir> (default cwd), --profile <file> (default
 * <root>/data/voiceprint/profile.json), --max-seconds <N> (default 20 per file).
 *
 * The enrollment sources are audio files — Telegram voice notes (.m4a/.ogg),
 * wav, or raw 16 kHz s16le `.pcm` — decoded with ffmpeg to 16 kHz mono; the
 * same feature extractor the listener uses (`voiceprint.ts`) turns each into
 * its voiced-frame MFCCs and the profile is the wearer's Gaussian over them.
 */
import { readFileSync } from "node:fs";
import { execFileSync } from "node:child_process";
import { resolve } from "node:path";
import {
  buildProfile,
  extractVoiceSample,
  leaveOneOutScores,
  readVoiceprintProfile,
  readVoiceprintProfiles,
  scoreVoiceSample,
  VOICEPRINT_DEFAULT_THRESHOLD,
  VOICEPRINT_DIMS,
  voiceprintProfilePath,
  voiceprintSpeakerPath,
  writeVoiceprintProfile,
  type VoiceSample,
} from "./voiceprint.js";

const USAGE = `skysuit-voiceprint — the enrolled voiceprints (<root>/data/voiceprint/profile.json = the wearer, <name>.json per additional speaker)

usage:
  yarn voiceprint enroll <audio files...> [--name <name>] [--threshold x] [--append]
  yarn voiceprint score <audio files...> [--name x]
  yarn voiceprint info

options:
  --root <dir>         repo root (config/, data/) — default: cwd
  --profile <file>     profile path — default: the file holding --name, else the wearer's
                       <root>/data/voiceprint/profile.json, else <root>/data/voiceprint/<name>.json
  --max-seconds <N>    decode at most N seconds of each file (default 20)
  -h, --help           this text`;

export interface VoiceprintCliOptions {
  command: "enroll" | "score" | "info" | "help";
  files: string[];
  root: string;
  profilePath?: string;
  name: string;
  /** true when --name was given on the command line */
  nameGiven: boolean;
  threshold?: number;
  append: boolean;
  maxSeconds: number;
}

export function parseVoiceprintArgs(argv: string[]): VoiceprintCliOptions {
  const opts: VoiceprintCliOptions = {
    command: "help",
    files: [],
    root: process.cwd(),
    name: "wearer",
    nameGiven: false,
    append: false,
    maxSeconds: 20,
  };
  let sawCommand = false;
  for (let i = 0; i < argv.length; i++) {
    const arg = argv[i]!;
    if (arg === "--help" || arg === "-h") opts.command = "help";
    else if (arg === "--name") {
      opts.name = argv[++i] ?? opts.name;
      opts.nameGiven = true;
    } else if (arg === "--root") opts.root = argv[++i] ?? opts.root;
    else if (arg === "--profile") opts.profilePath = argv[++i];
    else if (arg === "--threshold") opts.threshold = Number(argv[++i]);
    else if (arg === "--max-seconds") opts.maxSeconds = Number(argv[++i]) || 20;
    else if (arg === "--append") opts.append = true;
    else if (!sawCommand && (arg === "enroll" || arg === "score" || arg === "info")) {
      opts.command = arg;
      sawCommand = true;
    } else if (!arg.startsWith("-")) opts.files.push(arg);
    else throw new Error(`unknown option ${arg}`);
  }
  return opts;
}

/** Decode one audio file to 16 kHz mono Int16 PCM (raw `.pcm` is read as-is). */
export function decodeAudioFile(file: string, maxSeconds = 20): Int16Array {
  if (file.toLowerCase().endsWith(".pcm")) {
    const buf = readFileSync(file);
    const all = bufferToPcm(buf);
    const cap = Math.floor(maxSeconds * 16_000);
    return all.length <= cap ? all.slice() : all.slice(0, cap);
  }
  const out = execFileSync(
    "ffmpeg",
    ["-v", "error", "-i", file, "-t", String(maxSeconds), "-ac", "1", "-ar", "16000", "-f", "s16le", "pipe:1"],
    { maxBuffer: 256 * 1024 * 1024 },
  );
  return bufferToPcm(out);
}

function bufferToPcm(buf: Buffer): Int16Array {
  const ab = buf.buffer.slice(buf.byteOffset, buf.byteOffset + buf.length) as ArrayBuffer;
  return new Int16Array(ab, 0, Math.floor(ab.byteLength / 2));
}

export interface VoiceprintCliIO {
  log?: (line: string) => void;
  warn?: (line: string) => void;
}

export function runVoiceprintCli(argv: string[], io: VoiceprintCliIO = {}): number {
  const log = io.log ?? ((line: string) => console.log(line));
  const warn = io.warn ?? ((line: string) => console.error(line));
  const opts = parseVoiceprintArgs(argv);
  if (opts.command === "help") {
    log(USAGE);
    return 0;
  }
  const dataDir = resolve(opts.root, "data");
  const enrolled = readVoiceprintProfiles(dataDir);
  // THE TARGET FILE: --profile wins; else the file of the enrolled speaker
  // whose name is --name; else the wearer's profile.json when it is free (the
  // first enrolled speaker is the wearer), else <name>.json beside it.
  const targetFor = (name: string): string => {
    if (opts.profilePath) return opts.profilePath;
    const hit = enrolled.find((e) => e.profile.name.trim().toLowerCase() === name.trim().toLowerCase());
    if (hit) return hit.path;
    const wearer = voiceprintProfilePath(dataDir);
    if (!readVoiceprintProfile(wearer)) return wearer; // first speaker = the wearer
    return voiceprintSpeakerPath(dataDir, name);
  };
  const profilePath = targetFor(opts.name);

  const sampleOf = (file: string): VoiceSample | null => {
    const pcm = decodeAudioFile(file, opts.maxSeconds);
    const sample = extractVoiceSample(pcm);
    if (!sample) {
      warn(`${file}: too little voiced audio — skipped`);
      return null;
    }
    return sample;
  };

  if (opts.command === "enroll") {
    if (opts.files.length === 0) throw new Error("enroll needs at least one audio file");
    const samples: VoiceSample[] = [];
    for (const file of opts.files) {
      const s = sampleOf(file);
      if (s) samples.push(s);
    }
    if (samples.length === 0) throw new Error("enroll: no usable audio in the given files");
    const prev = opts.append ? readVoiceprintProfile(profilePath) : null;
    const profile = buildProfile(samples, {
      name: opts.name,
      threshold:
        opts.threshold !== undefined && Number.isFinite(opts.threshold)
          ? opts.threshold
          : prev
            ? prev.threshold
            : VOICEPRINT_DEFAULT_THRESHOLD,
    });
    if (prev) {
      // fold the previous model in as its own weight: blend by the frame counts
      const w = Math.max(0, prev.frames);
      const nextFrames = samples.reduce((n, s) => n + s.frames.length, 0);
      const blend = w + nextFrames;
      if (blend > 0 && w > 0) {
        for (let d = 0; d < profile.model.mean.length; d++) {
          profile.model.mean[d] = (prev.model.mean[d]! * w + profile.model.mean[d]! * nextFrames) / blend;
          profile.model.variance[d] =
            (prev.model.variance[d]! * w + profile.model.variance[d]! * nextFrames) / blend;
        }
      }
      profile.count = prev.count + samples.length;
      profile.frames = prev.frames + nextFrames;
      profile.createdAt = prev.createdAt || profile.createdAt;
    }
    writeVoiceprintProfile(profilePath, profile);
    const diag = leaveOneOutScores(samples);
    log(`voiceprint: ${samples.length} sample(s) → ${profilePath} (${profile.count} total, ${profile.frames} enrolled frames)`);
    log(
      `  name ${profile.name} · dims ${profile.dimensions} · threshold ${profile.threshold}` +
        (profile.f0Hz ? ` · f0 ${profile.f0Hz} Hz` : ""),
    );
    if (diag.scores.length > 0) {
      log(`  leave-one-out LLR: min ${diag.min.toFixed(3)} · median ${diag.median.toFixed(3)} · max ${diag.max.toFixed(3)} (n=${diag.scores.length})`);
    }
    return 0;
  }

  if (opts.command === "score") {
    const profiles = opts.nameGiven
      ? enrolled.filter((e) => e.profile.name.trim().toLowerCase() === opts.name.trim().toLowerCase())
      : enrolled;
    if (profiles.length === 0) {
      throw new Error(
        opts.nameGiven
          ? `no enrolled speaker named ${opts.name} in ${voiceprintProfilePath(dataDir)}'s dir (run: yarn voiceprint enroll --name ${opts.name} <files...>)`
          : `no voiceprint profile at ${voiceprintProfilePath(dataDir)} (run: yarn voiceprint enroll <files...>)`,
      );
    }
    if (opts.files.length === 0) throw new Error("score needs at least one audio file");
    for (const { profile } of profiles) log(`voiceprint ${profile.name} · threshold ${profile.threshold}`);
    let fails = 0;
    for (const file of opts.files) {
      const s = sampleOf(file);
      if (!s) {
        fails += 1;
        continue;
      }
      for (const { profile } of profiles) {
        const score = Math.round(scoreVoiceSample(s, profile.model) * 10_000) / 10_000;
        const match = score >= profile.threshold;
        log(
          `${match ? "MATCH " : "OTHER "} ${score.toFixed(3)}  ${profile.name}${match ? "" : " (below threshold)"}  ${file}`,
        );
      }
    }
    return fails > 0 ? 1 : 0;
  }

  if (opts.command === "info") {
    if (enrolled.length === 0) {
      log(`no voiceprint profile at ${voiceprintProfilePath(dataDir)}`);
      return 1;
    }
    for (const { path, profile } of enrolled) {
      log(`profile   ${path}`);
      log(`name      ${profile.name}`);
      log(`dims      ${profile.dimensions} (expected ${VOICEPRINT_DIMS})`);
      log(`threshold ${profile.threshold}`);
      log(`samples   ${profile.count} (${profile.frames} frames)`);
      if (profile.f0Hz !== undefined) log(`f0        ${profile.f0Hz} Hz`);
      log(`updated   ${profile.updatedAt}`);
    }
    return 0;
  }
  return 0;
}

const invoked = process.argv[1] && /voiceprint-cli\.(ts|js|mjs)$/.test(process.argv[1]);
if (invoked) {
  try {
    process.exit(runVoiceprintCli(process.argv.slice(2)));
  } catch (error) {
    console.error(`voiceprint: ${error instanceof Error ? error.message : String(error)}`);
    process.exit(1);
  }
}
