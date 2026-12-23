#!/usr/bin/env node
/**
 * skysuit — the developer CLI for the repo (`yarn skysuit <command>`).
 *
 * One front door for the build, dev and code-signing commands: the workspace
 * build (turbo), the Mac app bundle, the dev relaunch loop and code signing. Zero dependencies (node built-ins only); the root package runs
 * it from source through tsx, so `yarn install` is all it needs, and the root
 * postinstall compiles it to dist/ (its `bin` is `skysuit`).
 */
import { spawnSync } from "node:child_process";
import { existsSync } from "node:fs";
import { join, resolve } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";
import {
  AUDIO_MODELS,
  AudioModelError,
  audioModelStatus,
  defaultAudioModels,
  engineBinaryStatus,
  formatBytes,
  installAudioModel,
  modelById,
  resolveAudioPaths,
  wireAudioConfig,
  type AudioFetch,
  type AudioModelSpec,
  type AudioProgressEvent,
} from "./audio-models.js";

export const ROOT = fileURLToPath(new URL("../../../../", import.meta.url)).replace(/\/+$/, "");
export const MAC_DIR = join(ROOT, "skysuit/apps/skysuit-mac");
export const MAC_APP = join(MAC_DIR, "build", "Skysuit.app");
export const MAC_IDENTIFIER = "app.skysuit.mac";

export type FlagValue = string | true;

export interface Parsed {
  command: string;
  rest: string[];
  flags: Record<string, FlagValue>;
  help: boolean;
  dryRun: boolean;
}

export class UsageError extends Error {}

interface FlagSpec {
  bool?: string[];
  value?: string[];
  passthrough?: boolean;
}

/** Every command the CLI knows, and the flags each accepts. */
export const COMMANDS: Record<string, FlagSpec> = {
  build: { bool: ["ts-only", "mac-only"] },
  dev: { bool: ["no-ts", "no-launch"] },
  test: {},
  typecheck: {},
  lint: {},
  clean: {},
  "mac:build": {},
  "mac:dmg": {},
  "mac:open": {},
  "mac:sign": { value: ["identity", "app", "identifier"] },
  sign: { value: ["identity", "app", "identifier"] },
  audio: { bool: ["json", "force"], value: ["root", "config"] },
  agent: { bool: ["json"], value: ["driver", "root", "config"] },
  turn: { passthrough: true },
  listen: { passthrough: true },
  wire: { passthrough: true },
  door: { passthrough: true },
  code: { passthrough: true },
  voiceprint: { passthrough: true },
};

export const USAGE = `skysuit — the developer CLI for this repo

usage: yarn skysuit <command> [options]

build & dev
  build [--ts-only | --mac-only]        build the workspace (turbo) and the Mac app
  dev [--no-ts] [--no-launch]           build the workspace + Mac app, then relaunch Skysuit.app
  test                                  turbo run test (every package)
  typecheck                             turbo run typecheck
  lint                                  eslint skysuit/packages
  clean                                 turbo run clean (packages + app build dirs)

Mac app
  mac:build                             swift build + Scripts/build-app.sh → Skysuit.app (bumps build.txt)
  mac:open                              open the built Skysuit.app
  mac:dmg                               package Skysuit.app as build/Skysuit-<version>.dmg — the "drag to
                                        Applications" window (Skysuit.app + Applications link, Skysuit background)
  mac:sign [--identity <name>]          code-sign the built Skysuit.app (ad-hoc + stable designated
                                        requirement by default; --identity for a real signing cert)

signing
  sign mac [--identity <name>] [--app <path>] [--identifier <id>]
                                        same as mac:sign

audio models (installable locally — listen + speak)
  audio list [--json]                   the audio models and whether each is installed
  audio install [<id>…] [--force] [--json]
                                        download + verify the default set (or the named ids) into
                                        <data>/models/audio and wire skysuit.config.json
  audio status [--json]                 installed models, files and the engine binaries
  flags: --root <dir> (default: the repo root) · --config <file>

the agent (the built-in agent — one turn on this Mac)
  agent send "<utterance>" [--driver loop|pi|codex|claude] [--json]
                                        send ONE utterance to the built-in agent (one wake:
                                        utterance → context → model → action, journaled); --driver
                                        overrides agent.driver for this send only
  flags: --root <dir> (default: the repo root) · --config <file>

the package CLIs (args passed through)
  turn · listen · wire · door · code · voiceprint

global flags
  --dry-run                             print each command without running it
  -h, --help                            this text`;

export function parseArgs(argv: string[]): Parsed {
  const parsed: Parsed = { command: "", rest: [], flags: {}, help: false, dryRun: false };
  let i = 0;
  for (; i < argv.length; i++) {
    const arg = argv[i]!;
    if (arg === "--help" || arg === "-h") {
      parsed.help = true;
    } else if (arg === "--dry-run") {
      parsed.dryRun = true;
    } else if (arg.startsWith("-")) {
      throw new UsageError(`unknown option ${arg} (try: yarn skysuit --help)`);
    } else {
      parsed.command = arg;
      i++;
      break;
    }
  }
  if (!parsed.command) return parsed;
  if (parsed.command === "help") {
    parsed.rest = argv.slice(i);
    return parsed;
  }
  const spec = COMMANDS[parsed.command];
  if (!spec) return parsed; // the caller reports the unknown command
  if (spec.passthrough) {
    parsed.rest = argv.slice(i);
    return parsed;
  }
  const bools = new Set(spec.bool ?? []);
  const values = new Set(spec.value ?? []);
  for (; i < argv.length; i++) {
    const arg = argv[i]!;
    if (arg === "--help" || arg === "-h") {
      parsed.help = true;
      continue;
    }
    if (arg === "--dry-run") {
      parsed.dryRun = true;
      continue;
    }
    if (arg.startsWith("--")) {
      const eq = arg.indexOf("=");
      const name = eq >= 0 ? arg.slice(2, eq) : arg.slice(2);
      if (bools.has(name)) {
        if (eq >= 0) throw new UsageError(`--${name} takes no value`);
        parsed.flags[name] = true;
      } else if (values.has(name)) {
        if (eq >= 0) {
          parsed.flags[name] = arg.slice(eq + 1);
        } else {
          const value = argv[++i];
          if (value === undefined) throw new UsageError(`--${name} needs a value`);
          parsed.flags[name] = value;
        }
      } else {
        throw new UsageError(`unknown option --${name} for '${parsed.command}' (try: yarn skysuit --help)`);
      }
    } else {
      parsed.rest.push(arg);
    }
  }
  return parsed;
}

export interface Step {
  cmd: string;
  args: string[];
  cwd?: string;
  label?: string;
}

function quote(s: string): string {
  return /^[A-Za-z0-9_@%+=:,./-]+$/.test(s) ? s : `'${s.replace(/'/g, `'\\''`)}'`;
}

export function shellLine(step: Step): string {
  return [step.cmd, ...step.args].map(quote).join(" ");
}

/** Run the steps in order; the first non-zero exit stops the run and is returned. */
export function runSteps(steps: Step[], opts: { dryRun?: boolean; quiet?: boolean } = {}): number {
  for (const step of steps) {
    if (!opts.quiet) {
      if (step.label) console.log(`\n→ ${step.label}`);
      console.log(`  $ ${shellLine(step)}`);
    }
    if (opts.dryRun) continue;
    const res = spawnSync(step.cmd, step.args, {
      cwd: step.cwd ?? ROOT,
      stdio: "inherit",
      env: process.env,
    });
    if (res.error) {
      console.error(`skysuit: ${step.cmd}: ${res.error.message}`);
      return 1;
    }
    if (res.status !== 0) return res.status ?? 1;
  }
  return 0;
}

// ---- build & dev ----------------------------------------------------------

export function workspaceBuildStep(): Step {
  return { cmd: "yarn", args: ["run", "build"], label: "workspace build (turbo: tsc every package)" };
}

export function macBuildStep(): Step {
  return {
    cmd: "bash",
    args: [join(MAC_DIR, "Scripts", "build-app.sh")],
    label: "Mac app build (swift build + bundle → Skysuit.app)",
  };
}

export function macDmgStep(): Step {
  return {
    cmd: "bash",
    args: [join(MAC_DIR, "Scripts", "package-dmg.sh")],
    label: "Mac app package (Skysuit.app → build/Skysuit-<version>.dmg)",
  };
}

export function buildSteps(opts: { tsOnly?: boolean; macOnly?: boolean }): Step[] {
  if (opts.tsOnly && opts.macOnly) throw new UsageError("pick one: --ts-only or --mac-only");
  const steps: Step[] = [];
  if (!opts.macOnly) steps.push(workspaceBuildStep());
  if (!opts.tsOnly) steps.push(macBuildStep());
  return steps;
}

export function devSteps(opts: { noTs?: boolean } = {}): Step[] {
  const steps: Step[] = [];
  if (!opts.noTs) steps.push(workspaceBuildStep());
  steps.push(macBuildStep());
  return steps;
}

/** The pgrep/pkill pattern for a running instance of THIS app bundle. */
export function runningAppPattern(app: string = MAC_APP): string {
  return `${app}/Contents/MacOS/skysuit`;
}

/** Quit a running Skysuit.app (this bundle's path) and `open` the fresh build. */
export function relaunchMacApp(app: string = MAC_APP, dryRun = false): number {
  const pattern = runningAppPattern(app);
  const pids = (): string[] => {
    const res = spawnSync("pgrep", ["-f", pattern], { encoding: "utf8" });
    return (res.stdout ?? "").split(/\s+/).filter(Boolean);
  };
  if (dryRun) {
    console.log(`  $ pkill -f ${quote(pattern)}`);
    console.log(`  $ open ${quote(app)}`);
    return 0;
  }
  if (!existsSync(app)) {
    console.error(`skysuit: ${app} not found — run 'yarn skysuit mac:build' first`);
    return 1;
  }
  const running = pids();
  if (running.length) {
    console.log(`\n→ quit the running Skysuit.app (pid ${running.join(", ")})`);
    spawnSync("kill", running);
    for (let i = 0; i < 30; i++) {
      if (pids().length === 0) break;
      spawnSync("sleep", ["0.1"]);
    }
    const stubborn = pids();
    if (stubborn.length) spawnSync("kill", ["-9", ...stubborn]);
  }
  console.log(`\n→ open ${app}`);
  const open = spawnSync("open", [app], { stdio: "inherit" });
  return open.status ?? (open.error ? 1 : 0);
}

// ---- code signing ---------------------------------------------------------

export interface MacSignOptions {
  app?: string;
  identity?: string;
  identifier?: string;
}

/**
 * codesign steps for Skysuit.app.
 *
 * Default (no identity): ad-hoc with a STABLE designated requirement
 * (`=designated => identifier "app.skysuit.mac"`) — a plain ad-hoc signature's
 * designated requirement is its cdhash, which changes on every rebuild, so
 * macOS TCC drops the Screen Recording / Accessibility grants whenever the app
 * is rebuilt. With --identity: a real signing cert, hardened runtime + a
 * secure timestamp (the shape a Developer ID / notarized build needs).
 */
export function macSignSteps(opts: MacSignOptions = {}): Step[] {
  const app = opts.app ?? MAC_APP;
  const identifier = opts.identifier ?? MAC_IDENTIFIER;
  const signArgs = ["--force"];
  let label: string;
  if (opts.identity) {
    label = `code-sign ${identifier} with "${opts.identity}" (hardened runtime + timestamp)`;
    signArgs.push("--options", "runtime", "--timestamp", "--identifier", identifier, "--sign", opts.identity, app);
  } else {
    label = `code-sign ${identifier} ad-hoc (stable designated requirement)`;
    signArgs.push("--sign", "-", "-r", `=designated => identifier "${identifier}"`, app);
  }
  return [
    { cmd: "codesign", args: signArgs, label },
    { cmd: "codesign", args: ["--verify", "--deep", "--strict", "--verbose=2", app], label: "verify the signature" },
    { cmd: "codesign", args: ["-dv", "--verbose=2", app], label: "the signed identity + flags" },
  ];
}

// ---- audio models (`skysuit audio …`) -------------------------------------

export interface AudioCommandIO {
  log?: (line: string) => void;
  write?: (text: string) => void;
  error?: (line: string) => void;
  fetchImpl?: AudioFetch;
}

function describeState(state: string): string {
  return state === "installed" ? "installed" : state === "partial" ? "partial" : "not installed";
}

/**
 * The `audio install` progress reporter: human lines, or one JSON event per
 * line under `--json` (what the Mac app spawns and follows). `done` collects
 * the finished model ids in BOTH modes — the `done` event and the
 * skysuit.config.json wiring below key on it (measured: the
 * `--json` early return skipped the push, so a UI install emitted no `done`
 * event and never wired audio.asr / audio.tts).
 */
export function audioInstallEmitter(opts: {
  json: boolean;
  log: (line: string) => void;
  write: (text: string) => void;
  error: (line: string) => void;
}): { emit: (event: AudioProgressEvent) => void; done: string[] } {
  const { json, log, write, error } = opts;
  const done: string[] = [];
  const lastShown = new Map<string, number>();
  const emit = (event: AudioProgressEvent) => {
    if (event.event === "model-done") done.push(event.model);
    if (json) {
      log(JSON.stringify(event));
      return;
    }
    if (event.event === "model-start") {
      log(`\n→ ${event.model} (${formatBytes(event.bytes)})`);
    } else if (event.event === "file-start") {
      log(`  ↓ ${event.file}`);
    } else if (event.event === "file-progress") {
      // human progress: a TTY gets one rewriting line; a pipe gets 10% steps
      if (process.stdout.isTTY) {
        write(`\r    ${event.percent.toFixed(1)}%  ${formatBytes(event.bytes)} / ${formatBytes(event.totalBytes)}   `);
      } else {
        const step = Math.floor(event.percent / 10);
        if (lastShown.get(event.file) !== step) {
          lastShown.set(event.file, step);
          log(`    ${event.percent.toFixed(0)}%  ${formatBytes(event.bytes)} / ${formatBytes(event.totalBytes)}`);
        }
      }
    } else if (event.event === "file-skip") {
      log(`  ✓ ${event.file} — already installed`);
    } else if (event.event === "file-done") {
      if (process.stdout.isTTY) write("\r" + " ".repeat(60) + "\r");
      log(`  ✓ ${event.file} (${formatBytes(event.bytes)})`);
    } else if (event.event === "model-done") {
      log(`  ✓ ${event.model} installed`);
    } else if (event.event === "model-error") {
      error(`  ✗ ${event.model}: ${event.error}`);
    }
  };
  return { emit, done };
}

/** `skysuit audio list|status|install` — the installer the Mac app spawns and follows. */
export async function audioCommand(parsed: Parsed, io: AudioCommandIO = {}): Promise<number> {
  const log = io.log ?? ((line: string) => console.log(line));
  const write = io.write ?? ((text: string) => process.stdout.write(text));
  const error = io.error ?? ((line: string) => console.error(line));
  const sub = parsed.rest[0] ?? "list";
  const ids = parsed.rest.slice(1);
  const json = parsed.flags["json"] === true;
  const force = parsed.flags["force"] === true;
  const rootFlag = flagString(parsed, "root");
  const configFlag = flagString(parsed, "config");
  const paths = resolveAudioPaths({
    root: rootFlag ?? ROOT,
    ...(configFlag !== undefined ? { configPath: configFlag } : {}),
  });

  if (sub === "list" || sub === "status") {
    const models = AUDIO_MODELS.map((m) => audioModelStatus(m, paths.modelsDir));
    if (json) {
      log(
        JSON.stringify({
          modelsDir: paths.modelsDir,
          configPath: paths.configPath,
          models,
          ...(sub === "status" ? { engines: engineBinaryStatus() } : {}),
        }),
      );
      return 0;
    }
    for (const m of models) {
      const mark = m.state === "installed" ? "✓" : m.state === "partial" ? "…" : " ";
      log(
        `${mark} ${m.id.padEnd(14)} ${m.kind}  ${describeState(m.state).padEnd(13)} ${formatBytes(m.bytes)} / ${formatBytes(m.totalBytes)}  ${m.label}`,
      );
    }
    if (sub === "status") {
      const engines = engineBinaryStatus();
      log(`engines: whisper-cli ${engines.whisperCli ?? "missing (install whisper.cpp — e.g. brew install whisper-cpp)"}`);
      log(`         piper       ${engines.piper ?? "missing (install piper-tts — e.g. pip3 install piper-tts)"}`);
    }
    log(`models dir: ${paths.modelsDir}`);
    return 0;
  }

  if (sub !== "install") throw new UsageError("usage: yarn skysuit audio list | status | install [<id>…]");

  const wanted: AudioModelSpec[] = [];
  if (ids.length === 0) {
    wanted.push(...defaultAudioModels());
  } else {
    for (const id of ids) {
      const spec = modelById(id);
      if (!spec) {
        error(`skysuit: unknown audio model '${id}' — known: ${AUDIO_MODELS.map((m) => m.id).join(", ")}`);
        return 2;
      }
      wanted.push(spec);
    }
  }

  let rc = 0;
  const { emit, done } = audioInstallEmitter({ json, log, write, error });

  for (const model of wanted) {
    try {
      await installAudioModel({
        model,
        modelsDir: paths.modelsDir,
        force,
        onProgress: emit,
        ...(io.fetchImpl ? { fetchImpl: io.fetchImpl } : {}),
      });
    } catch (err) {
      rc = 1;
      const message = err instanceof Error ? err.message : String(err);
      emit({ event: "model-error", model: model.id, error: message });
      if (err instanceof AudioModelError) continue;
      throw err;
    }
  }

  if (done.length) {
    const wired = wireAudioConfig({ root: paths.root, configPath: paths.configPath, modelsDir: paths.modelsDir });
    if (json) {
      log(
        JSON.stringify({
          event: "done",
          installed: done,
          configPath: paths.configPath,
          configChanged: wired.changed,
          asr: wired.asr,
          tts: wired.tts,
        }),
      );
    } else {
      log(`\nconfig: ${paths.configPath} ${wired.changed ? "updated" : "already up to date"}`);
      const engines = engineBinaryStatus();
      if (!engines.whisperCli) log("note: whisper-cli is not on PATH — `yarn listen` with the whisper-cli backend needs it (brew install whisper-cpp)");
      if (!engines.piper) log("note: piper is not installed — local Piper voices need it (pip3 install piper-tts)");
    }
  }
  return rc;
}

// ---- the agent (`skysuit agent send …`) -----------------------------------

/** The turn engines the CLI accepts for `--driver`: loop · pi · codex · claude. */
export const AGENT_DRIVERS = ["loop", "pi", "codex", "claude"] as const;

export interface AgentSendOptions {
  utterance: string;
  driver?: string;
  root?: string;
  config?: string;
  json?: boolean;
}

/**
 * The `agent send` command: one utterance to the built-in agent through the
 * host's own turn CLI (`yarn turn`). The app speaks the wire and the host is a
 * CLI; `--driver` picks the turn engine for this send only.
 */
export function agentSteps(opts: AgentSendOptions): Step[] {
  if (!opts.utterance.trim()) throw new UsageError("agent send needs an utterance");
  if (opts.driver !== undefined && !(AGENT_DRIVERS as readonly string[]).includes(opts.driver)) {
    throw new UsageError(`unknown driver '${opts.driver}' — pick one of: ${AGENT_DRIVERS.join(", ")}`);
  }
  const args = ["run", "turn", opts.utterance];
  if (opts.driver !== undefined) args.push("--driver", opts.driver);
  if (opts.root !== undefined) args.push("--root", opts.root);
  if (opts.config !== undefined) args.push("--config", opts.config);
  if (opts.json) args.push("--json");
  return [{ cmd: "yarn", args, label: "one turn through the built-in agent" }];
}

export function agentCommand(parsed: Parsed): number {
  const sub = parsed.rest[0];
  if (sub !== "send") {
    throw new UsageError('usage: yarn skysuit agent send "<utterance>" [--driver loop|pi|codex|claude] [--json]');
  }
  const utterance = parsed.rest.slice(1).join(" ").trim();
  if (!utterance) throw new UsageError("agent send needs an utterance");
  const driver = flagString(parsed, "driver");
  const root = flagString(parsed, "root");
  const config = flagString(parsed, "config");
  const json = parsed.flags.json === true;
  const steps = agentSteps({
    utterance,
    ...(driver !== undefined ? { driver } : {}),
    ...(root !== undefined ? { root } : {}),
    ...(config !== undefined ? { config } : {}),
    ...(json ? { json } : {}),
  });
  // --json is what a caller parses: the step banner would land on stdout ahead of the record
  return runSteps(steps, { dryRun: parsed.dryRun, quiet: json });
}

// ---- dispatch -------------------------------------------------------------

function flagString(parsed: Parsed, name: string): string | undefined {
  const v = parsed.flags[name];
  return typeof v === "string" ? v : undefined;
}

function macSign(parsed: Parsed): number {
  const app = flagString(parsed, "app") ?? MAC_APP;
  if (!parsed.dryRun && !existsSync(app)) {
    console.error(`skysuit: ${app} not found — run 'yarn skysuit mac:build' first`);
    return 1;
  }
  const identity = flagString(parsed, "identity");
  const identifier = flagString(parsed, "identifier");
  const steps = macSignSteps({
    app,
    ...(identity !== undefined ? { identity } : {}),
    ...(identifier !== undefined ? { identifier } : {}),
  });
  return runSteps(steps, { dryRun: parsed.dryRun });
}

export function dispatch(argv: string[]): number | Promise<number> {
  const parsed = parseArgs(argv);
  if (parsed.help || parsed.command === "" || parsed.command === "help") {
    console.log(USAGE);
    return parsed.command === "" && !parsed.help ? 1 : 0;
  }
  if (!COMMANDS[parsed.command]) {
    console.error(`skysuit: unknown command '${parsed.command}' (try: yarn skysuit --help)`);
    return 2;
  }
  const dryRun = parsed.dryRun;

  switch (parsed.command) {
    case "audio":
      return audioCommand(parsed);
    case "agent":
      return agentCommand(parsed);
    case "build":
      return runSteps(
        buildSteps({ tsOnly: parsed.flags["ts-only"] === true, macOnly: parsed.flags["mac-only"] === true }),
        { dryRun },
      );
    case "dev": {
      const rc = runSteps(devSteps({ noTs: parsed.flags["no-ts"] === true }), { dryRun });
      if (rc !== 0) return rc;
      if (parsed.flags["no-launch"] === true) return 0;
      return relaunchMacApp(MAC_APP, dryRun);
    }
    case "test":
    case "typecheck":
    case "lint":
    case "clean":
      return runSteps([{ cmd: "yarn", args: ["run", parsed.command], label: `yarn ${parsed.command}` }], { dryRun });
    case "mac:build":
      return runSteps([macBuildStep()], { dryRun });
    case "mac:dmg":
      return runSteps([macDmgStep()], { dryRun });
    case "mac:open": {
      if (!dryRun && !existsSync(MAC_APP)) {
        console.error(`skysuit: ${MAC_APP} not found — run 'yarn skysuit mac:build' first`);
        return 1;
      }
      return runSteps([{ cmd: "open", args: [MAC_APP], label: "open Skysuit.app" }], { dryRun });
    }
    case "mac:sign":
      return macSign(parsed);
    case "sign": {
      const which = parsed.rest[0];
      if (which === "mac") return macSign(parsed);
      throw new UsageError("usage: yarn skysuit sign mac [options]");
    }
    default:
      // passthrough to the package CLIs: turn · listen · wire · door · code · voiceprint
      return runSteps([{ cmd: "yarn", args: ["run", parsed.command, ...parsed.rest], label: `yarn ${parsed.command}` }], { dryRun });
  }
}

export async function main(argv: string[]): Promise<number> {
  try {
    return await dispatch(argv);
  } catch (err) {
    if (err instanceof UsageError) {
      console.error(`skysuit: ${err.message}`);
      return 2;
    }
    throw err;
  }
}

// Run only when executed directly (never on import — a test imports these helpers).
const invoked = process.argv[1] ? pathToFileURL(resolve(process.argv[1])).href : "";
if (invoked && invoked === import.meta.url) {
  main(process.argv.slice(2)).then(
    (code) => {
      process.exitCode = code;
    },
    (err) => {
      console.error(err);
      process.exitCode = 1;
    },
  );
}
