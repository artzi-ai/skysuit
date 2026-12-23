/**
 * skysuit-hostd — the IN-APP AGENT HOST: the sidecar the Mac app
 * runs while its agent is on.
 *
 * The app is a suit; the brain is the host. Until this daemon the host only ran
 * as a one-shot CLI turn (`yarn turn "<utterance>"`), so nothing inside the app
 * could act on what the wearer said. `hostd` is that missing loop, bundled
 * beside the CLI (`dist/host.js`, the same single-file recipe as `listen.js`):
 *
 *   <data>/transcript/live.json   the listener's live ring (the wearer's utterance,
 *                                 the name addresser's `mark.act` on the ones
 *                                 addressed to the agent)
 *        ↓  poll (default 500 ms)
 *   addressedEntries(ring)         `mark.act === true`, not acknowledged, not the
 *                                 agent's own row / an echo / an event / an interim
 *        ↓  one at a time
 *   host.turn(text)               the host writes `<data>/status.json` (the bubble
 *                                 paints thinking/acting), the journal, memory,
 *                                 and speaks the reply
 *        ↓  done
 *   acknowledge the ring entry     the wire's `mark-handled` shape — `act: false`,
 *                                 `acknowledged: true`, by "agent" — written back to
 *                                 live.json, so a restart never re-runs a turn
 *
 * Address-only, never a tick: an utterance nobody addressed to the agent is never
 * acted on (no mark, no turn). One turn at a time: a second marked utterance waits
 * in the ring until the first settles.
 *
 * The daemon seeds its handled set with the entries already on the ring at start:
 * a host that starts while the agent is switched on must not answer what was said
 * before it existed.
 *
 * A bundled app root (`Contents/Resources`: `skysuit/packages` and no
 * `package.json`) resolves to the user's Skysuit home (`~/.skysuit`, SKYSUIT_HOME
 * overrides) — the same rule as `listen-cli`'s `resolveListenRoot` and the audio
 * CLI's `resolveAudioPaths` — so the daemon reads the config/data the app reads.
 *
 * THE APPROVAL BRIDGE: a provider-CLI driver asks about a call its
 * allowlist does not cover (every shell/python command) through an approval card.
 * The daemon mirrors the live driver's pending cards to `<data>/approvals.json`
 * for the Mac app's card UI, takes the app's answer from
 * `<data>/approval-answer.json`, hands it to `host.approve()` and removes the file.
 * It runs on the same poll interval but beside the turn (a card is raised WHILE
 * a turn is waiting on it), and the mirror is cleared on stop.
 */
import { appendFileSync, existsSync, mkdirSync, readFileSync, renameSync, rmSync, writeFileSync } from "node:fs";
import { dirname, join, resolve } from "node:path";
import { pathToFileURL } from "node:url";
import { isBundledSkysuitRoot, loadConfig, skysuitHome } from "@skysuit/config";
import type { LiveTranscriptFeed, SkinVoice, TranscriptEntry } from "@skysuit/contracts";
import type { DriverApproval, UpdateInput, UpdateResult } from "@skysuit/agent";
import { WireClient } from "@skysuit/wire";
import { syncAssistExec } from "./assist-exec.js";
import { createHost, type Host } from "./host.js";
import { sayWithTimeout } from "./impls.js";
import { resolveSkinVoice } from "./skin-voice.js";
import { TIMINGS_FILE, sampleKeyUsage, writeLocalTimings } from "./timings.js";

/** `<data>/transcript/live.json` — the ring the listener writes and the bubble paints. */
export const LIVE_FEED_FILE = "live.json";

/** `<data>/approvals.json` — the host's pending approval cards, mirrored for the app's card UI. */
export const APPROVALS_FILE = "approvals.json";

/** `<data>/approval-answer.json` — the app's answer to one card (`{ id, accept }`). */
export const APPROVAL_ANSWER_FILE = "approval-answer.json";

/** `<data>/session.jsonl` — the agent's turn journal (the debug view tails it). */
export const SESSION_FILE = "session.jsonl";

/** `<data>/wire.sock` — the running Skysuit.app's wire (speak · observe · act · draw). */
export const WIRE_SOCKET_FILE = "wire.sock";

/**
 * THE APP'S WIRE VOICE: `<data>/wire.sock` is the one
 * door that both SPEAKS in the suit voice and writes the line where the app
 * shows it — `<data>/transcript/agent.json` (the chat window + karaoke) and
 * `spoken.jsonl` (the timings HUD's voice leg). The default `voice.speak` impl
 * called macOS `say` directly, so a local hostd turn's reply never reached the
 * chat window and the timings HUD's `voiceAt` stayed null.
 */
export interface HostdWireVoice {
  /** Speak one line over the app's wire (`say`); false when the wire is unreachable. */
  say(text: string, options?: { askAt?: string }): Promise<boolean>;
  /** Close the socket (the daemon is stopping). */
  close(): void;
}

export function hostdWireVoice(socketPath: string, onError?: (message: string) => void): HostdWireVoice {
  let client: WireClient | null = null;
  let warned = "";
  return {
    async say(text, options = {}) {
      const line = text.trim();
      if (!line) return false;
      try {
        const wire = (client ??= new WireClient({ socketPath }));
        await wire.say(line, options.askAt ? { askAt: options.askAt } : {});
        warned = "";
        return true;
      } catch (err) {
        const message = err instanceof Error ? err.message : String(err);
        // one line per distinct failure — a quiet daemon stays quiet while the wire is down
        if (message !== warned) {
          warned = message;
          onError?.(`hostd: wire say failed — ${message}`);
        }
        return false;
      }
    },
    close() {
      client?.close();
      client = null;
    },
  };
}

/**
 * THE `app.update` TOOL, over the app's wire `update` method: status · check ·
 * install. The Mac app owns the manifest, the download, the verification and the
 * bundle swap — hostd only asks and reports. A `check` is async on the app's side,
 * so this polls the snapshot until the check has landed (or gives up).
 */
export function hostdUpdateImpl(socketPath: string): (input: UpdateInput) => Promise<UpdateResult> {
  let client: WireClient | null = null;
  const wire = () => (client ??= new WireClient({ socketPath }));
  return async (input) => {
    const action = input.action ?? "status";
    if (action !== "check") return wire().request<UpdateResult>("update", { action });
    await wire().request<UpdateResult>("update", { action: "check" });
    for (let i = 0; i < 40; i++) {
      await new Promise((resolveWait) => setTimeout(resolveWait, 250));
      const snap = await wire().request<UpdateResult>("update", { action: "status" });
      if (snap.state !== "checking") return snap;
    }
    return wire().request<UpdateResult>("update", { action: "status" });
  };
}

/**
 * `voice.speak` for the in-app host: the app's wire `say` first (the suit voice,
 * the chat row, spoken.jsonl), the host's own macOS `say` only when the wire is
 * unreachable (e.g. a CLI hostd run with no app).
 */
export function wireFirstSpeak(
  voice: HostdWireVoice,
  fallback?: (text: string) => Promise<void>,
): (text: string) => Promise<void> {
  return async (text) => {
    if (await voice.say(text)) return;
    if (fallback) return fallback(text);
    throw new Error("voice.speak: the Skysuit wire is unreachable — is the app running?");
  };
}

/**
 * Whether this turn already spoke the reply text through `voice.speak` (so hostd
 * does not say it a second time). The built-in loop keeps the call's arguments;
 * a provider-CLI driver (codex · claude) records only the tool's name — treated
 * as already spoken.
 */
export function alreadySpoke(
  toolCalls: ReadonlyArray<{ name: string; args?: Record<string, unknown> }> | undefined,
  reply: string,
): boolean {
  const want = reply.trim();
  if (!want) return false;
  return (toolCalls ?? []).some((call) => {
    if (call.name !== "voice.speak") return false;
    const text = (call.args as { text?: unknown } | undefined)?.text;
    if (typeof text !== "string") return true;
    return text.trim() === want;
  });
}

/**
 * Append ONE hostd line (turn start · settle with ms · turn failed) to the turn
 * journal the debug view reads, so the panel shows the daemon's own view of a
 * turn beside the harness's wake/model/tool/settle steps.
 * Best-effort: a journal line must never take the daemon down.
 */
export function journalHostd(stateDir: string, record: Record<string, unknown>, at: string = new Date().toISOString()): void {
  try {
    mkdirSync(stateDir, { recursive: true });
    appendFileSync(join(stateDir, SESSION_FILE), `${JSON.stringify({ at, ...record })}\n`);
  } catch {
    // a debug line must never take the daemon down
  }
}

/** Atomically write a JSON body (tmp + rename) into `<data>`. */
function writeJsonFile(file: string, body: unknown): boolean {
  try {
    mkdirSync(dirname(file), { recursive: true });
    const tmp = join(dirname(file), `.tmp-${process.pid}-${Date.now()}.json`);
    writeFileSync(tmp, `${JSON.stringify(body, null, 2)}\n`);
    renameSync(tmp, file);
    return true;
  } catch {
    return false;
  }
}

/** The identity of an entry in the live ring (`at|sourceId`) — the same key the app uses. */
export function entryKey(entry: Pick<TranscriptEntry, "at" | "sourceId">): string {
  return `${entry.at}|${entry.sourceId}`;
}

/**
 * The root the host reads config + data from: a bundled app's Resources
 * resolves to the user's Skysuit home (the app bundle carries no user config);
 * a source checkout keeps everything in place.
 */
export function resolveHostRoot(root: string, env: Record<string, string | undefined> = process.env): string {
  const given = resolve(root);
  return isBundledSkysuitRoot(given) ? skysuitHome(env) : given;
}

/**
 * The utterances the agent will act on, oldest first: marked `act` by the name
 * addresser and NOT yet acknowledged — never an interim, an echo, a stage
 * direction (`event`), or the agent's own row.
 */
export function addressedEntries(entries: TranscriptEntry[]): TranscriptEntry[] {
  return entries.filter((entry) => {
    if (entry.mark?.act !== true || entry.mark.acknowledged === true) return false;
    if (entry.interim === true || entry.echo === true || entry.event !== undefined) return false;
    // the app writes its own spoken rows as sourceKind "agent" (a string the audio
    // contract's AudioSourceKind does not name) — never an utterance to act on
    if ((entry.sourceKind as string) === "agent") return false;
    return typeof entry.text === "string" && entry.text.trim().length > 0;
  });
}

/** Read the live ring (empty on a missing/unreadable feed — the listener writes it atomically). */
export function readLiveFeed(file: string): TranscriptEntry[] {
  try {
    const raw = JSON.parse(readFileSync(file, "utf8")) as LiveTranscriptFeed;
    return Array.isArray(raw?.entries) ? raw.entries : [];
  } catch {
    return [];
  }
}

/**
 * Mark one ring entry acknowledged in live.json — the wire's `mark-handled`
 * shape (`act: false`, `acknowledged: true`, by "agent") so the bubble drops
 * the WILL ACT highlight and a restarted host does not run the turn again.
 * Best-effort: a missing entry or an unwritable file is not an error here.
 */
export function acknowledgeEntry(
  file: string,
  key: Pick<TranscriptEntry, "at" | "sourceId">,
  at: string = new Date().toISOString(),
  reason: string = "handled by the in-app host",
): boolean {
  let feed: LiveTranscriptFeed;
  try {
    feed = JSON.parse(readFileSync(file, "utf8")) as LiveTranscriptFeed;
  } catch {
    return false;
  }
  if (!Array.isArray(feed?.entries)) return false;
  const index = feed.entries.findIndex((e) => entryKey(e) === entryKey(key));
  if (index < 0) return false;
  const entry = feed.entries[index]!;
  const mark = {
    ...(entry.mark ?? { by: "agent" }),
    act: false,
    acknowledged: true,
    by: "agent" as const,
    reason,
    at,
  };
  feed.entries[index] = { ...entry, mark };
  feed.at = at;
  try {
    mkdirSync(dirname(file), { recursive: true });
    const tmp = join(dirname(file), `.tmp-hostd-${process.pid}`);
    writeFileSync(tmp, `${JSON.stringify(feed, null, 2)}\n`);
    renameSync(tmp, file);
    return true;
  } catch {
    return false;
  }
}

const USAGE = `skysuit-hostd — the in-app agent host: acts on the utterance addressed to the agent

usage:
  yarn hostd [options]

  watches <data>/transcript/live.json (the listener's live ring) and runs ONE
  host turn for each new utterance the wearer addressed to the agent — the
  name addresser's mark.act, acknowledged back into the ring once the turn
  settles. The host writes <data>/status.json (the bubble paints thinking /
  acting), the journal, memory, and speaks the reply. One turn at a time,
  address-only (an unmarked utterance is never acted on).

options:
  --root <dir>       repo root (config/, data/, plugins/) — default: cwd
  --config <file>    config file — default: <root>/config/skysuit.config.json
  --poll-ms <ms>     how often the live ring is read (default 500)
  --run-ms <ms>      stop after N milliseconds (smoke tests)
  --quiet            no per-turn lines (startup + errors only — the Mac app runs it this way)
  -h, --help         this text`;

export interface HostdOptions {
  root: string;
  configPath?: string;
  pollMs?: number;
  runMs?: number;
  quiet?: boolean;
  /** test seam: log a line (default console.log when not quiet) */
  log?: (line: string) => void;
  /** test seam: the host factory (default createHost) */
  openHost?: (options: { root: string; configPath?: string }) => Promise<Host>;
  /** test seam: the live ring path (default <root>/<data>/transcript/live.json) */
  feedPath?: string;
  /** test seam: the approvals mirror path (default <root>/<data>/approvals.json) */
  approvalsPath?: string;
  /** test seam: the answer file the app writes (default <root>/<data>/approval-answer.json) */
  answerPath?: string;
  /** test seam: the app's wire socket (default <root>/<data>/wire.sock) */
  wireSocket?: string;
  /** test seam: stop the loop (a fresh AbortController is wired to SIGINT/SIGTERM in main) */
  signal?: AbortSignal;
}

export interface HostdHandle {
  /** the live ring path this daemon reads */
  feedPath: string;
  /** the approvals mirror this daemon writes (the app's card UI reads it) */
  approvalsPath: string;
  /** stop polling (waits for an in-flight turn to settle) */
  stop(): void;
  /** one pass: act on the OLDEST addressed utterance not yet handled; false when there was none */
  pollOnce(): Promise<boolean>;
  /** mirror the driver's pending approval cards to <data>/approvals.json and take an answer from the app */
  syncApprovals(): Promise<void>;
  /** run the assist actions the app approved (<data>/assist-exec.json → <data>/assist-results/<id>.json) */
  syncAssist(): Promise<number>;
}

export interface HostdParsed {
  root: string;
  configPath?: string;
  pollMs: number;
  runMs?: number;
  quiet: boolean;
  help: boolean;
}

export function parseHostdArgs(argv: string[]): HostdParsed {
  const opts: HostdParsed = { root: process.cwd(), pollMs: 500, quiet: false, help: false };
  for (let i = 0; i < argv.length; i += 1) {
    const arg = argv[i]!;
    if (arg === "--help" || arg === "-h") opts.help = true;
    else if (arg === "--quiet") opts.quiet = true;
    else if (arg === "--root") opts.root = argv[++i] ?? opts.root;
    else if (arg === "--config") opts.configPath = argv[++i];
    else if (arg === "--poll-ms") {
      const value = Number(argv[++i]);
      if (!Number.isFinite(value) || value <= 0) throw new Error("--poll-ms needs a positive number of milliseconds");
      opts.pollMs = value;
    } else if (arg === "--run-ms") {
      const value = Number(argv[++i]);
      if (!Number.isFinite(value) || value <= 0) throw new Error("--run-ms needs a positive number of milliseconds");
      opts.runMs = value;
    } else throw new Error(`unknown option ${arg} (try --help)`);
  }
  return opts;
}

/**
 * Start the daemon: read the live ring on a poll interval, and for each new
 * addressed utterance run ONE host turn and acknowledge it. Resolves once the
 * loop is wired (the handle drives/stops it).
 */
export async function startHostd(options: HostdOptions): Promise<HostdHandle> {
  const root = resolveHostRoot(options.root);
  const log = options.log ?? (options.quiet ? () => {} : (line: string) => console.log(line));
  const configPath = options.configPath ?? join(root, "config", "skysuit.config.json");
  const configured = loadConfig(configPath).config;
  const configuredData = resolve(root, configured.directories.data);
  // the journal lives where the host's AgentState writes it: dirname(memory.file), else <data>
  const configuredState = configured.memory?.file ? dirname(resolve(root, configured.memory.file)) : configuredData;
  const feedPath = options.feedPath ?? join(configuredData, "transcript", LIVE_FEED_FILE);
  const approvalsPath = options.approvalsPath ?? join(configuredData, APPROVALS_FILE);
  const answerPath = options.answerPath ?? join(configuredData, APPROVAL_ANSWER_FILE);
  const wireSocket = options.wireSocket ?? join(configuredData, WIRE_SOCKET_FILE);
  const voice = hostdWireVoice(wireSocket, log);
  // THE ASSIST EXECUTOR: the app's assist session writes the actions the owner
  // allowed to <data>/assist-exec.json; hostd runs them (shell · logs · screen-mac via the
  // wire) and writes one result file each. The wire client is lazy — no wire, no cost.
  let assistWire: WireClient | null = null;
  const assistObserve = async (kind: "screenshot"): Promise<Record<string, unknown>> => {
    const wire = (assistWire ??= new WireClient({ socketPath: wireSocket }));
    return wire.observe({ kind });
  };
  const openHost =
    options.openHost ??
    ((opts: { root: string; configPath?: string }) => {
      const skinVoice: SkinVoice | undefined = resolveSkinVoice(root, configured);
      return createHost({
        root: opts.root,
        ...(opts.configPath !== undefined ? { configPath: opts.configPath } : {}),
        // the loop's voice.speak speaks through the app's wire `say` 
        impls: {
          speak: wireFirstSpeak(
            voice,
            process.platform === "darwin"
              ? (text) => sayWithTimeout(text, undefined, skinVoice)
              : undefined,
          ),
          update: hostdUpdateImpl(wireSocket),
        },
      });
    });

  const handled = new Set<string>();
  // the ring as it stood when the host came up is NOT the host's to act on — the
  // wearer said it before the agent was switched on. Acknowledge the addressed ones
  // as skipped in the ring, so they do not sit as phantom QUEUE rows in the timings
  // HUD.
  const ringAtStart = readLiveFeed(feedPath);
  for (const entry of ringAtStart) handled.add(entryKey(entry));
  for (const entry of addressedEntries(ringAtStart)) {
    acknowledgeEntry(feedPath, entry, new Date().toISOString(), "skipped — it was in the ring before the host started");
  }

  let host: Host | null = null;
  let stopped = false;
  let turning = false;
  let assistBusy = false;
  let timer: ReturnType<typeof setInterval> | null = null;
  /** the last approvals body written to `<data>/approvals.json` (only a CHANGE is written) */
  let lastApprovals = "";
  /** when the timings HUD feed was last recomputed on the poll beat (throttled ~1 s) */
  let lastTimingsAt = 0;

  /**
   * The approval-card bridge (the app's GUI reads `<data>/approvals.json` and writes
   * `<data>/approval-answer.json`): mirror the live driver's pending cards out, take the
   * user's answer in and hand it to the driver's approve(), then clear the answer file.
   * Runs beside the turn poll — a card is raised WHILE a turn is waiting on it.
   */
  async function syncApprovals(): Promise<void> {
    if (!host || stopped) return;
    try {
      const readCards = (): DriverApproval[] => (typeof host?.approvals === "function" ? host.approvals() : []);
      const cards = readCards();
      const json = JSON.stringify(cards);
      if (json !== lastApprovals) {
        lastApprovals = json;
        writeJsonFile(approvalsPath, { at: new Date().toISOString(), approvals: cards });
      }
      let answer: { id?: unknown; accept?: unknown; always?: unknown } | null = null;
      try {
        answer = JSON.parse(readFileSync(answerPath, "utf8"));
      } catch {
        answer = null;
      }
      if (!answer) return;
      rmSync(answerPath, { force: true });
      if (typeof answer.id !== "string" || !answer.id) return;
      if (typeof host.approve !== "function") return;
      const accept = answer.accept === true;
      const always = answer.always === true;
      const ok = await host.approve(answer.id, accept, always);
      log(
        `hostd: approval ${answer.id} — ${accept ? (always ? "always" : "once") : "denied"}${ok ? "" : " (no longer pending)"}`,
      );
      // the approve() call may have left a different card set — mirror it on the next pass
      const after = readCards();
      const afterJson = JSON.stringify(after);
      if (afterJson !== lastApprovals) {
        lastApprovals = afterJson;
        writeJsonFile(approvalsPath, { at: new Date().toISOString(), approvals: after });
      }
    } catch {
      // a bridge failure must never take the daemon down
    }
  }

  /** One assist-executor pass (skipped while one is in flight — the interval is 500 ms). */
  async function syncAssist(): Promise<number> {
    if (stopped || assistBusy) return 0;
    assistBusy = true;
    try {
      return await syncAssistExec(configuredData, { log, observe: assistObserve });
    } catch {
      return 0;
    } finally {
      assistBusy = false;
    }
  }

  async function pollOnce(): Promise<boolean> {
    if (stopped || turning) return false;
    const next = addressedEntries(readLiveFeed(feedPath)).find((e) => !handled.has(entryKey(e)));
    if (!next) return false;
    handled.add(entryKey(next));
    turning = true;
    const text = next.text.trim();
    journalHostd(configuredState, { kind: "hostd", event: "turn-start", text: text.slice(0, 200) });
    try {
      log(`hostd: turn — ${text.slice(0, 80)}`);
      if (!host) host = await openHost({ root, configPath });
      const settle = await host.turn(text);
      journalHostd(configuredState, {
        kind: "hostd",
        event: "settle",
        reply: settle.reply ? settle.reply.slice(0, 500) : null,
        toolCalls: settle.toolCalls.length,
        ms: settle.elapsedMs,
        stopRequested: settle.stopRequested,
      });
      const reply = settle.reply ? settle.reply.slice(0, 80) : "(no reply)";
      log(
        `hostd: settle — ${reply} · ${settle.toolCalls.length} tool call(s) · ${settle.elapsedMs} ms` +
          `${settle.stopRequested ? " · STOPPED" : ""}`,
      );
      // THE REPLY SHOWS + SPEAKS: the loop's reply is text — say it over
      // the app's wire so it lands in transcript/agent.json (chat window, karaoke)
      // and spoken.jsonl — unless the turn already spoke that exact line itself.
      const replyText = settle.reply?.trim() ?? "";
      if (replyText && !alreadySpoke(settle.toolCalls, replyText)) {
        const askAt = next.endedAt || next.at;
        const said = await voice.say(replyText, askAt ? { askAt } : {});
        log(`hostd: reply ${said ? "spoken" : "not shown (wire unreachable)"} — ${replyText.slice(0, 80)}`);
      }
    } catch (err) {
      const message = err instanceof Error ? err.message : String(err);
      journalHostd(configuredState, { kind: "hostd", event: "turn-failed", error: message });
      log(`hostd: turn failed — ${message}`);
      // the harness writes thinking/acting and only settles to idle on a clean wake —
      // a thrown turn must not leave the bubble painting thinking
      try {
        host?.statusFeed.write("idle", { note: `hostd: turn failed — ${message}` });
      } catch {
        // a status write must never take the daemon down
      }
    } finally {
      acknowledgeEntry(feedPath, next);
      // the timings HUD's feed for a local-agent machine (no separate writer here):
      // recompute <data>/timings.json from the journal + transcript files after
      // every turn, so the panel shows this turn's legs as they landed.
      // A cloud-keyed agent also takes one key-usage reading first (free
      // GET /api/v1/key, throttled 30 s) so the COST rows + burn graph fill in
      //.
      try {
        await sampleKeyUsage({ dataDir: configuredData, provider: configured.model.provider });
      } catch {
        // a cost reading must never take the daemon down
      }
      try {
        writeLocalTimings(configuredData);
      } catch {
        // a timings write must never take the daemon down
      }
      turning = false;
    }
    return true;
  }

  function stop(): void {
    if (stopped) return;
    stopped = true;
    if (timer) {
      clearInterval(timer);
      timer = null;
    }
    voice.close();
    assistWire?.close();
    assistWire = null;
    const h = host;
    host = null;
    if (h) void h.close().catch(() => {});
    // the card must not outlive the daemon that raised it
    if (lastApprovals !== "[]") writeJsonFile(approvalsPath, { at: new Date().toISOString(), approvals: [] });
  }

  if (options.signal) {
    if (options.signal.aborted) stop();
    else options.signal.addEventListener("abort", () => stop(), { once: true });
  }
  if (!stopped)
    timer = setInterval(() => {
      void syncApprovals();
      void syncAssist();
      void pollOnce();
      // THE WORKING / QUEUE ROWS ARE LIVE: recompute the timings HUD
      // feed on the poll beat (throttled to ~1 s) — so the running turn shows under
      // WORKING and a waiting addressed ask under QUEUE while they happen, not only
      // once a turn has settled.
      const nowMs = Date.now();
      if (nowMs - lastTimingsAt >= 1000) {
        lastTimingsAt = nowMs;
        try {
          writeLocalTimings(configuredData);
        } catch {
          // a timings write must never take the daemon down
        }
      }
    }, options.pollMs ?? 500);
  // give the HUD a feed as soon as the host is up (empty turns until one lands)
  try {
    if (!existsSync(join(configuredData, TIMINGS_FILE))) writeLocalTimings(configuredData);
  } catch {
    // never fatal
  }
  // a first key-usage reading so the COST rows + burn graph have a baseline before
  // the first turn lands (free call; a no-op for a local model / no key)
  void sampleKeyUsage({ dataDir: configuredData, provider: configured.model.provider })
    .then(() => {
      try {
        writeLocalTimings(configuredData);
      } catch {
        // never fatal
      }
    })
    .catch(() => {});
  log(`hostd: watching ${feedPath} (poll ${options.pollMs ?? 500} ms)`);
  return { feedPath, approvalsPath, stop, pollOnce, syncApprovals, syncAssist };
}

export async function main(argv: string[]): Promise<number> {
  const opts = parseHostdArgs(argv);
  if (opts.help) {
    console.log(USAGE);
    return 0;
  }
  const ac = new AbortController();
  const onSignal = () => ac.abort();
  process.once("SIGINT", onSignal);
  process.once("SIGTERM", onSignal);
  const handle = await startHostd({
    root: opts.root,
    ...(opts.configPath !== undefined ? { configPath: opts.configPath } : {}),
    pollMs: opts.pollMs,
    quiet: opts.quiet,
    signal: ac.signal,
  });
  // a run-ms smoke gets one pass per poll until the clock runs out
  if (opts.runMs !== undefined) {
    const until = Date.now() + opts.runMs;
    while (!ac.signal.aborted && Date.now() < until) {
      // the ring may already hold an addressed utterance; a smoke test should not wait for a poll
      await handle.pollOnce();
      await handle.syncApprovals();
      await handle.syncAssist();
      await new Promise((r) => setTimeout(r, Math.min(opts.pollMs, Math.max(1, until - Date.now()))));
    }
    handle.stop();
    return 0;
  }
  // wait until SIGINT/SIGTERM (the interval keeps the loop alive)
  await new Promise<void>((resolveWait) => {
    if (ac.signal.aborted) return resolveWait();
    ac.signal.addEventListener("abort", () => resolveWait(), { once: true });
  });
  handle.stop();
  return 0;
}

const entry = process.argv[1];
if (entry && import.meta.url === pathToFileURL(entry).href) {
  main(process.argv.slice(2)).then(
    (code) => {
      process.exitCode = code;
    },
    (err: unknown) => {
      console.error(err instanceof Error ? err.message : String(err));
      process.exitCode = 1;
    },
  );
}
