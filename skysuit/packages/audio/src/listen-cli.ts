import { appendFileSync, existsSync, mkdirSync, readFileSync } from "node:fs";
import { isAbsolute, join, resolve } from "node:path";
import { pathToFileURL } from "node:url";
import { isBundledSkysuitRoot, loadConfig, skysuitHome } from "@skysuit/config";
import type { AudioAsrConfig, AsrEngine, SkysuitConfig, TranscriptEntry } from "@skysuit/contracts";
import { OpenAiCompatibleAsr, WhisperCliAsr } from "./asr.js";
import { nameAddresser } from "./address.js";
import { echoClassifier } from "./echo.js";
import { eventClassifier } from "./events.js";
import { LiveTranscript, transcriptDirectory } from "./live.js";
import { audioDirectory } from "./level.js";
import { ROOM_DEFAULTS, RoomListener, type RoomListenerOptions, type UtteranceDiagnostic } from "./room.js";
import { SpoolAudioCapture, spoolDirectory } from "./spool.js";
import { TranscriptStore } from "./transcript.js";
import {
  readVoiceprintProfiles,
  VoiceprintIdentifier,
  voiceprintDir,
  type VoiceprintProfile,
} from "./voiceprint.js";

/**
 * skysuit-listen — the hear-the-room listener.
 *
 * Reads what the Mac app's capture backend writes into the spool
 * (`<data>/audio/spool` — the app → listener transport, ahead of the wire)
 * and runs the room loop: RoomListener (utterance gate) → ASR →
 * dated TranscriptEntry (`<data>/transcript/YYYY-MM-DD.jsonl`) + the live feed
 * the bubble paints (`<data>/transcript/live.json`) + the name Addresser mark.
 */

const USAGE = `skysuit-listen — hear the room: spool → RoomListener → ASR → dated transcript + live feed

usage:
  yarn listen [options]

  reads <root>/config/skysuit.config.json (else the local preset), watches the Mac
  app's audio spool (<root>/<directories.data>/audio/spool), transcribes each utterance
  with config.audio.asr (whisper-cli + a ggml model, or an /v1/audio/transcriptions
  endpoint — WhisperLiveKit on :8001 by default), appends it to the day's
  JSONL, and pushes it onto <data>/transcript/live.json for the bubble.

while an utterance is still open the listener re-transcribes it every ~600 ms and
upserts an 'interim' caption into live.json (the bubble shows the words as they
are spoken); the closed utterance's final entry replaces it.

options:
  --root <dir>       repo root (config/, data/) — default: cwd
  --config <file>    config file — default: <root>/config/skysuit.config.json
  --run-ms <ms>      stop after N milliseconds (smoke tests)
  --json             print each new entry as one JSON line
  --quiet            no per-entry lines (startup + errors only — the Mac app runs it this way)
  -h, --help         this text`;

export interface ListenCliOptions {
  root: string;
  configPath?: string;
  runMs?: number;
  json: boolean;
  quiet: boolean;
  help: boolean;
}

export function parseArgs(argv: string[]): ListenCliOptions {
  const opts: ListenCliOptions = { root: process.cwd(), json: false, quiet: false, help: false };
  for (let i = 0; i < argv.length; i++) {
    const arg = argv[i]!;
    if (arg === "--help" || arg === "-h") opts.help = true;
    else if (arg === "--json") opts.json = true;
    else if (arg === "--quiet") opts.quiet = true;
    else if (arg === "--root") opts.root = argv[++i] ?? opts.root;
    else if (arg === "--config") opts.configPath = argv[++i];
    else if (arg === "--run-ms") {
      const value = Number(argv[++i]);
      if (!Number.isFinite(value) || value <= 0) throw new Error("--run-ms needs a positive number of milliseconds");
      opts.runMs = value;
    } else throw new Error(`unknown option ${arg} (try --help)`);
  }
  return opts;
}

/**
 * The root the listener reads config + data from. A bundled app's Resources is read-only-ish and
 * carries no user config, so — like the audio CLI (`resolveAudioPaths`) and the Mac app
 * (`SkysuitPaths`) — a bundle root resolves to the user's Skysuit home (`~/.skysuit`,
 * SKYSUIT_HOME overrides). A source checkout keeps everything in place.
 */
export function resolveListenRoot(
  root: string,
  env: Record<string, string | undefined> = process.env,
): string {
  const given = resolve(root);
  return isBundledSkysuitRoot(given) ? skysuitHome(env) : given;
}

/**
 * The language an OpenAI-compatible endpoint is asked for: an explicit fixed
 * `language` wins; else a ONE-entry `languages` list (the endpoint takes one
 * language form field — several allowed languages leave it to its own auto).
 */
export function endpointLanguage(fromConfig: AudioAsrConfig): string | undefined {
  const fixed = fromConfig.language?.trim();
  if (fixed && fixed.toLowerCase() !== "auto") return fixed;
  const allowed = (fromConfig.languages ?? []).map((l) => String(l ?? "").trim().toLowerCase()).filter((l) => l && l !== "auto");
  if (allowed.length === 1) return allowed[0];
  return fixed || undefined;
}

/** The ASR the listener runs, from the config's `audio.asr`. A relative modelPath resolves against `root` (the `skysuit audio install` wiring stores `./data/models/audio/…`). */
export function buildAsr(fromConfig: AudioAsrConfig | undefined, root?: string): AsrEngine {
  if (!fromConfig) {
    throw new Error(
      'audio.asr is not configured — set audio.asr.engine to "whisper-cli" (with modelPath) or "endpoint" (url + model) in skysuit.config.json',
    );
  }
  if (fromConfig.engine === "whisper-cli") {
    if (!fromConfig.modelPath) {
      throw new Error("audio.asr.engine = whisper-cli needs modelPath (a ggml whisper model, e.g. ggml-small.en.bin)");
    }
    const modelPath = root && !isAbsolute(fromConfig.modelPath) ? resolve(root, fromConfig.modelPath) : fromConfig.modelPath;
    return new WhisperCliAsr({
      modelPath,
      ...(fromConfig.binary !== undefined ? { binary: fromConfig.binary } : {}),
      ...(fromConfig.language !== undefined ? { language: fromConfig.language } : {}),
      ...(fromConfig.languages !== undefined ? { languages: fromConfig.languages } : {}),
      ...(fromConfig.threads !== undefined ? { threads: fromConfig.threads } : {}),
    });
  }
  if (fromConfig.engine === "endpoint") {
    return new OpenAiCompatibleAsr({
      ...(fromConfig.url !== undefined ? { url: fromConfig.url } : {}),
      ...(fromConfig.model !== undefined ? { model: fromConfig.model } : {}),
      ...(endpointLanguage(fromConfig) !== undefined ? { language: endpointLanguage(fromConfig) } : {}),
    });
  }
  throw new Error(`unknown audio.asr.engine "${String((fromConfig as { engine?: unknown }).engine)}" — use "whisper-cli" or "endpoint"`);
}

export interface ListenWiring {
  config: SkysuitConfig;
  configSource: "preset" | "file";
  configPath: string | null;
  capture: SpoolAudioCapture;
  asr: AsrEngine;
  listener: RoomListener;
  transcriptDir: string;
  spoolDir: string;
  /** the names the name addresser marks as addressed (config.identity.name + the active roster agent) */
  addressedNames: string[];
  /** every enrolled speaker's voiceprint (`<data>/voiceprint`: the wearer + any additional enrolled speaker) */
  voiceprints?: VoiceprintProfile[];
}

/**
 * The ACTIVE roster agent's name from `<data>/agents.json` — the Mac app's roster
 * (`{ active: id|null, agents: [{ id, name, … }] }`, `AgentRosterStore`). Undefined when the
 * file is absent/unreadable or no agent is active.
 */
export function activeAgentName(dataDir: string): string | undefined {
  try {
    const body = JSON.parse(readFileSync(join(dataDir, "agents.json"), "utf8")) as {
      active?: unknown;
      agents?: Array<{ id?: unknown; name?: unknown }>;
    };
    if (typeof body.active !== "string") return undefined;
    const rec = (body.agents ?? []).find((a) => a && a.id === body.active);
    return typeof rec?.name === "string" ? rec.name : undefined;
  } catch {
    return undefined;
  }
}

/**
 * The names the listener answers to: `config.identity.name` plus the ACTIVE roster agent's
 * name. The New Agent wizard's Agent Name used to reach only
 * `agents.json` — never `config.identity.name` (default "Skysuit") — so an agent called
 * "Agent" was woken by "Skysuit" only. Activation now also writes `identity.name`; reading
 * the roster here covers installs already past the wizard (and a hand-set config).
 */
export function addressedNames(config: SkysuitConfig, root: string): string[] {
  const out: string[] = [];
  const add = (name: unknown) => {
    if (typeof name !== "string") return;
    const trimmed = name.trim();
    if (!trimmed) return;
    if (out.some((n) => n.toLowerCase() === trimmed.toLowerCase())) return;
    out.push(trimmed);
  };
  add(config.identity.name);
  add(activeAgentName(resolve(root, config.directories.data)));
  return out;
}

/** Wire the listener over a config — the one place the parts meet (also the test seam). */
export function createListenListener(
  config: SkysuitConfig,
  root: string,
  hooks: {
    onEntry?: (entry: TranscriptEntry) => void;
    onInterim?: (entry: TranscriptEntry) => void;
    onUtteranceDiagnostic?: (diagnostic: UtteranceDiagnostic) => void;
    onError?: RoomListenerOptions["onError"];
  } = {},
): ListenWiring {
  const transcriptDir = transcriptDirectory(config, root);
  const spoolDir = spoolDirectory(config, root);
  const capture = new SpoolAudioCapture({ dir: spoolDir, gapMs: ROOM_DEFAULTS.silenceMs });
  const asr = buildAsr(config.audio.asr, root);
  const store = new TranscriptStore({ dir: transcriptDir });
  const live = new LiveTranscript({ dir: transcriptDir });
  const addressed = addressedNames(config, root);
  const addresser = nameAddresser({ names: addressed });
  const isEcho = echoClassifier(transcriptDir);
  // every closed utterance's audio diagnostic lands beside the audio dir
  // (`<data>/audio/diagnostics.jsonl`) — the READING that lets a later run set
  // the gate from the room's own measured floor (after utterances kept running
  // to the 15 s cap)
  // the voiceprint: every enrolled speaker profile in `<data>/voiceprint`
  // (`profile.json` = the wearer, plus `<name>.json` per additional enrolled
  // speaker) grades every microphone utterance; the best-scoring
  // profile names the speaker, a match is folded back into that profile, a
  // non-match is `unknown` (never marked will-act) and its audio is kept in
  // `<data>/voiceprint/inbox/` so it can be enrolled (`yarn voiceprint enroll
  // --name <name> <wav>`). The identifier re-reads the dir when a speaker is added.
  const dataDir = resolve(root, config.directories.data);
  const enrolled = readVoiceprintProfiles(dataDir);
  const voiceprint = enrolled.length
    ? new VoiceprintIdentifier(
        enrolled.map((e) => e.profile),
        { profilesDir: voiceprintDir(dataDir) },
      )
    : undefined;
  const diagDir = audioDirectory(config, root);
  const diagPath = join(diagDir, "diagnostics.jsonl");
  const onUtteranceDiagnostic = (diagnostic: UtteranceDiagnostic) => {
    try {
      mkdirSync(diagDir, { recursive: true });
      appendFileSync(diagPath, `${JSON.stringify(diagnostic)}\n`);
    } catch {
      // a diagnostic write must never take the listener down
    }
    hooks.onUtteranceDiagnostic?.(diagnostic);
  };
  const listener = new RoomListener({
    capture,
    asr,
    store,
    live,
    addresser,
    // echo marking: a mic utterance that matches the line
    // the suit itself just spoke is flagged `echo: true` before the addresser;
    // then a pure non-speech stage direction ("*cough*") is stamped `event`
    // (a cough is something that happens, not words said)
    classify: (entry) => eventClassifier(isEcho(entry)),
    ...(voiceprint ? { voiceprint } : {}),
    ...(voiceprint ? { unmatchedAudioDir: join(voiceprintDir(dataDir), "inbox") } : {}),
    onUtteranceDiagnostic,
    // live partial captions: while an utterance is still open, re-transcribe it
    // as soon as new audio lands into an interim live.json row (words as soon
    // as they are said). The spacing
    // floor was 600 ms, which on the old 500 ms spool chunk meant an interim
    // only every ~1 s on top of the ASR round trip; it is now 150 ms, so the
    // first chunk of an utterance already asks for words and every chunk after
    // it refreshes them (the in-flight gate bounds the rate to the ASR itself).
    // the adaptive noise-floor gate (noiseFloorRatio 2): a mic whose ambient
    // floor sits above speechRms 220 read as permanent speech and ran every
    // utterance to the 15 s cap (143 of 153 finals in one measured session). With the ratio
    // on, a frame is voiced only at >= max(speechRms, 2 × the 5th-percentile
    // frame RMS of the last 15 s) — the floor is measured, not picked.
    config: { inputs: config.audio.inputs, partialEveryMs: 150, partialMinNewMs: 150, noiseFloorRatio: 2 },
    ...(hooks.onEntry ? { onEntry: hooks.onEntry } : {}),
    ...(hooks.onInterim ? { onInterim: hooks.onInterim } : {}),
    onError: hooks.onError ?? ((error, context) => {
      console.error(`listen: error in ${context.stage}${context.sourceId ? ` (${context.sourceId})` : ""}: ${error instanceof Error ? error.message : String(error)}`);
    }),
  });
  return {
    config,
    configSource: "preset",
    configPath: null,
    capture,
    asr,
    listener,
    transcriptDir,
    spoolDir,
    addressedNames: addressed,
    ...(enrolled.length ? { voiceprints: enrolled.map((e) => e.profile) } : {}),
  };
}

export async function main(argv: string[]): Promise<number> {
  const opts = parseArgs(argv);
  if (opts.help) {
    console.log(USAGE);
    return 0;
  }
  const given = resolve(opts.root);
  const root = resolveListenRoot(given);
  const configPath = opts.configPath ?? join(root, "config", "skysuit.config.json");
  const loaded = loadConfig(configPath);
  const show = (entry: TranscriptEntry) => {
    if (opts.quiet) return;
    if (opts.json) {
      console.log(JSON.stringify(entry));
      return;
    }
    const mark = entry.mark?.act ? "[ACT]" : "[   ]";
    const who = entry.speaker ?? (entry.sourceKind === "microphone" ? "mic" : entry.sourceKind);
    console.log(`${mark} ${entry.at} ${who}: ${entry.text}`);
  };
  // a live interim caption (the utterance is still open) prints as [ ~ ] and
  // refreshes the same line's text as the speaker talks; --json keeps it one entry
  const showInterim = (entry: TranscriptEntry) => {
    if (opts.quiet) return;
    if (opts.json) {
      console.log(JSON.stringify(entry));
      return;
    }
    const who = entry.speaker ?? (entry.sourceKind === "microphone" ? "mic" : entry.sourceKind);
    console.log(`[ ~ ] ${entry.at} ${who}: ${entry.text}`);
  };
  const showDiag = (d: UtteranceDiagnostic) => {
    if (opts.quiet) return;
    console.log(
      `[diag] ${d.at} ${d.sourceId} dur=${Math.round(d.durationMs)}ms voiced=${Math.round(d.voicedMs)}ms close=${d.closeReason} floor=${Math.round(d.floorRms)} threshold=${Math.round(d.thresholdRms)} rms[p10=${Math.round(d.p10Rms)} p50=${Math.round(d.p50Rms)} p90=${Math.round(d.p90Rms)} max=${Math.round(d.maxRms)}]`,
    );
  };
  const wiring = createListenListener(loaded.config, root, { onEntry: show, onInterim: showInterim, onUtteranceDiagnostic: showDiag });
  wiring.configSource = loaded.source;
  wiring.configPath = loaded.path;

  const manifestPresent = existsSync(join(wiring.spoolDir, "sources.json"));
  console.log(`root       ${root}${root !== given ? ` (bundle root ${given})` : ""}`);
  console.log(`config     ${loaded.source === "file" ? loaded.path : `preset (${loaded.config.preset ?? "local"} — no config file)`}`);
  console.log(`asr        ${wiring.asr.id}`);
  console.log(`spool      ${wiring.spoolDir}${manifestPresent ? "" : " (no sources.json yet — waiting for the Mac app's capture)"}`);
  console.log(`transcript ${wiring.transcriptDir}`);
  console.log(`addressing ${wiring.addressedNames.map((n) => `"${n}"`).join(", ")}`);
  console.log(
    wiring.voiceprints && wiring.voiceprints.length
      ? `voiceprint ${wiring.voiceprints
          .map(
            (p) =>
              `${p.name} (${p.count} samples, threshold ${p.threshold}${p.f0Hz ? `, f0 ${p.f0Hz} Hz` : ""})`,
          )
          .join(" · ")}`
      : "voiceprint none (no <data>/voiceprint/profile.json)",
  );

  const started = await wiring.listener.start();
  console.log(`listening  ${started.map((s) => `${s.kind}:${s.id}`).join(", ") || "(no sources)"}`);

  let stopping = false;
  const stop = async () => {
    if (stopping) return;
    stopping = true;
    await wiring.listener.stop();
    await wiring.listener.idle();
  };
  const onSignal = () => {
    void stop().then(() => process.exit(0));
  };
  process.on("SIGINT", onSignal);
  process.on("SIGTERM", onSignal);

  if (opts.runMs !== undefined) {
    await new Promise((r) => setTimeout(r, opts.runMs));
    await stop();
    return 0;
  }
  // stay alive until a signal (the poll timer holds the loop open)
  await new Promise<void>(() => {});
  return 0;
}

const invoked = process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href;
if (invoked) {
  main(process.argv.slice(2)).then(
    (code) => process.exit(code),
    (error) => {
      console.error(`listen: ${error instanceof Error ? error.message : String(error)}`);
      process.exit(1);
    },
  );
}
