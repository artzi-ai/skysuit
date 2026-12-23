import { existsSync, mkdirSync, readFileSync, renameSync, writeFileSync } from "node:fs";
import { join, resolve } from "node:path";
import { CONFIG_FILENAME, loadConfig } from "@skysuit/config";
import { loadSkins, mixSkins } from "@skysuit/skins";
import type { SkinManifest, SkinVoice, TranscriptDevice, TranscriptEdit, TranscriptEntry } from "@skysuit/contracts";
import type { WireState } from "@skysuit/wire";
import { latestRepliesFor, latestReplyFor, readReplies, type LinkReply } from "./duplex.js";
import { DEFAULT_SCREEN, readScreen, type ScreenSpec } from "./screen.js";

/**
 * THE SUIT'S STATE, AS THE IPHONE SEES IT — the one window the link serves.
 *
 * Everything here is read from files the live suit already writes, so the
 * link adds NO state of its own: the link is a door, not a second store.
 *
 *   <data>/transcript/live.json   the room's newest line (speaker + text)
 *   <data>/transcript/agent.json  the agent's own newest spoken line
 *   <data>/timings.json           the WORKING list + the QUEUE counts
 *   <data>/mute.json              the mute gate
 *   <data>/audio/level.json       the live audio level the skin's face reacts to (0…1; stale → 0)
 *   <data>/lens.json              the lens focus / camera proximity the HAL face reacts to (0 far … 1 near)
 *   <data>/skin-pick.json         the skin the Mac's menu last activated (else config identity.skin)
 *   the wire's `state`            version · seat · agent.speaking
 */

export interface LinkDevice {
  id: string;
  /** host = the Mac running the suit; companion = a phone that registered */
  role: "host" | "companion";
  platform: string;
  name: string;
  model: string;
  os: string;
  online: boolean;
  /** ISO instant this device was last seen (host = the moment the state was composed) */
  lastSeen: string;
  /** companion only: 0..1 battery, when the phone reports it */
  battery?: number;
  /** host only: the IPv4 addresses the phone can reach it on (LAN · tailnet) */
  addresses?: string[];
}

/** What the phone POSTs to /device — every field but id is optional so a new app version never breaks. */
export interface DeviceRegistration {
  id?: string;
  name?: string;
  model?: string;
  systemVersion?: string;
  battery?: number;
}

export interface TimingsWorkingItem {
  code?: string;
  text?: string;
  detail?: string;
  short?: string;
  priority?: string;
  at?: string;
}

export interface TimingsFile {
  at?: string;
  working?: { count?: number; items?: TimingsWorkingItem[] };
  queue?: { waiting?: number; running?: number; utterances?: number; groups?: number };
}

export interface LiveFile {
  at?: string;
  entries?: TranscriptEntry[];
}

export interface AgentFile {
  at?: string;
  entries?: Array<{
    at?: string;
    speaker?: string;
    text?: string;
    sourceId?: string;
    sourceKind?: string;
    startedAt?: string;
    device?: TranscriptDevice;
    edited?: TranscriptEdit;
  }>;
}

export interface MuteFile {
  at?: string;
  muted?: boolean;
}

/**
 * Write the suit's ACTIVE LISTENING master gate —
 * the same file the Mac app writes and the camera watch reads. The link's `POST /mic`
 * calls this so the phone's "Mac mic" chip toggles the SUIT (the Mac app watches the
 * gate: AppController.reloadMuteGate). Atomic: the watchers poll the file.
 */
export function writeMuteGate(dataDir: string, muted: boolean, now: Date = new Date()): MuteFile {
  const gate: MuteFile = { muted, at: now.toISOString() };
  const path = join(dataDir, "mute.json");
  mkdirSync(dataDir, { recursive: true });
  const tmp = `${path}.tmp-${process.pid}-${Math.random().toString(36).slice(2, 8)}`;
  writeFileSync(tmp, JSON.stringify(gate));
  renameSync(tmp, path);
  return gate;
}

/** `<data>/audio/level.json` — written by the audio stack's `LiveLevel` (skysuit/packages/audio/src/level.ts). */
export interface LevelFile {
  at?: string;
  level?: number;
  sourceId?: string;
}

/** A level older than this reads as silence — the Mac app's own staleness window (AudioLevel.swift). */
export const LEVEL_STALE_MS = 1500;

/** Pure: the fresh audio level from the feed, 0 when missing or stale. */
export function freshLevel(file: LevelFile | null | undefined, now: Date): number {
  const level = typeof file?.level === "number" && Number.isFinite(file.level) ? file.level : 0;
  const at = file?.at ? Date.parse(file.at) : Number.NaN;
  if (!Number.isFinite(at) || now.getTime() - at > LEVEL_STALE_MS) return 0;
  return Math.max(0, Math.min(1, level));
}

/** `<data>/lens.json` — the lens focus feed the Mac app watches (LensFocus.swift): 0 far … 1 near. */
export interface LensFocusFile {
  at?: string;
  focus?: number;
}

/** The Mac app's neutral lens focus (`SkinGlyph.defaultFocus`): half way, far ↔ near. */
export const DEFAULT_LENS_FOCUS = 0.5;

/**
 * Pure: the lens focus from its feed, clamped 0…1, the default when the feed
 * is absent or malformed. NO staleness window — the Mac's LensFocusController
 * keeps the last value the camera wrote (a face that stops being seen stays
 * where it was, it does not jump back to the middle).
 */
export function linkFocus(file: LensFocusFile | null | undefined): number {
  const focus = file?.focus;
  if (typeof focus !== "number" || !Number.isFinite(focus)) return DEFAULT_LENS_FOCUS;
  return Math.max(0, Math.min(1, focus));
}

export interface SkinPickFile {
  skin?: string;
}

/**
 * THE MAC'S ACTIVE SKIN AS THE PHONE DRAWS IT — the palette reduced to the
 * colours the phone paints, and the ink the skin names for each of the phone's
 * four suit states. Sampled from the same `skin-pick.json` / `identity.skin`
 * the Mac app reads (`SkinController.swift`), resolved through @skysuit/skins
 * so a mix (`<base>+hal-9000`) reads the same on both screens.
 */
/**
 * The skin's drawn FACE family — the same families the Mac app's face
 * renderer picks from the skin's behaviours: crt · cylon · spark · lens ·
 * ring-dot · reticle · generic (no behaviour match — the phone's own ring).
 */
export type LinkFace = "crt" | "cylon" | "spark" | "lens" | "ring-dot" | "reticle" | "generic";

/**
 * THE WAVEFORM'S DRAWN ELEMENT on the phone — skinnable, like the Mac's skins,
 * so each skin can draw a different element:
 *   bars — vertical level bars (the Mac's waveBars)
 *   line — an oscilloscope line across the strip
 *   dots — a row of dots pulsing with the voice
 * A skin names its own in `states.listening.look.wave`; with no token the
 * face family picks one (crt/ring-dot/spark/reticle → bars, cylon → line,
 * lens → dots).
 */
export type LinkWave = "bars" | "line" | "dots";

const LINK_WAVES = new Set<string>(["bars", "line", "dots"]);

export interface LinkSkin {
  /** the active id, or a mix joined by `+` */
  id: string;
  name: string;
  /** palette.surface — the glass behind the cards */
  background: string;
  ink: string;
  inkDim: string;
  accent: string;
  /** the skin's drawn face family, from its behaviours (or a state's `bar: lens`) */
  face: LinkFace;
  /** the skin's waveform element (`states.listening.look.wave`, else the face family's default) */
  wave: LinkWave;
  /** face colours: the CRT screen + its casing, and the power LED (palette keys when the skin names them) */
  screen: string;
  casing: string;
  casingLight: string;
  casingDark: string;
  led: string;
  /** per phone suit state: listening ← `listening`, working ← `thinking`, speaking ← `acting`, muted ← `muted-ring` */
  inkByState: { listening: string; working: string; speaking: string; muted: string };
}

/** Pure: the face family a skin manifest names, mirroring the Mac app's renderer order. */
export function skinFace(skin: SkinManifest): LinkFace {
  const ids = new Set((skin.behaviours ?? []).map((b) => b.id));
  if (ids.has("crt-face")) return "crt";
  if (ids.has("spark-face")) return "spark";
  if (ids.has("cylon-eye")) return "cylon";
  if (ids.has("lens-glow")) return "lens";
  if (ids.has("ring-dot")) return "ring-dot";
  if (ids.has("reticle")) return "reticle";
  const bars = Object.values(skin.states ?? {}).map((s) => s?.look?.["bar"]);
  if (bars.includes("lens")) return "lens";
  return "generic";
}

/**
 * Pure: the waveform element a skin draws on the phone — its own
 * `states.listening.look.wave` token when it names one of the three, else the
 * default for its face family (a skin with no face behaviour keeps bars).
 */
export function skinWave(skin: SkinManifest): LinkWave {
  const token = skin.states?.["listening"]?.look?.["wave"];
  if (token && LINK_WAVES.has(token)) return token as LinkWave;
  switch (skinFace(skin)) {
    case "cylon":
      return "line";
    case "lens":
      return "dots";
    default:
      return "bars";
  }
}

/** Split a skin mix list ("<base>+hal-9000") into its ids. */
export function parseSkinIds(mix: string): string[] {
  return mix
    .split("+")
    .map((id) => id.trim())
    .filter(Boolean);
}

/** Pure: a resolved skin manifest → the compact record the phone draws from. */
export function resolveLinkSkin(skin: SkinManifest): LinkSkin {
  const palette = skin.palette ?? {};
  const ink = palette["ink"] ?? "#f5f7fa";
  const inkDim = palette["ink-dim"] ?? ink;
  const accent = palette["accent"] ?? "#4da3ff";
  const inkFor = (state: string): string => {
    const token = skin.states?.[state]?.look?.["ink"];
    if (!token) return accent;
    if (token.startsWith("var:")) return palette[token.slice(4)] ?? ink;
    if (token.startsWith("#")) return token;
    return ink;
  };
  return {
    id: skin.id,
    name: skin.name,
    background: palette["surface"] ?? "#12151acc",
    ink,
    inkDim,
    accent,
    face: skinFace(skin),
    wave: skinWave(skin),
    screen: palette["screen"] ?? palette["surface"] ?? "#12151acc",
    casing: palette["casing"] ?? "#c8c0ae",
    casingLight: palette["casing-light"] ?? "#eee7d5",
    casingDark: palette["casing-dark"] ?? "#777162",
    led: palette["led"] ?? accent,
    inkByState: {
      listening: inkFor("listening"),
      working: inkFor("thinking"),
      speaking: inkFor("acting"),
      muted: palette["muted-ring"] ?? inkDim,
    },
  };
}

/**
 * Read the skin the Mac is wearing: `<data>/skin-pick.json` (the menu's pick)
 * wins, else the config's `identity.skin`. Null when no skin resolves — the
 * phone then keeps its own default palette. Never throws: a broken skin file
 * must not take the whole link down.
 */
function loadSkinPool(root: string): Map<string, SkinManifest> {
  const pool = new Map<string, SkinManifest>();
  for (const [id, skin] of loadSkins(resolve(root, "skysuit", "packages", "skins", "examples"))) pool.set(id, skin);
  for (const [id, skin] of loadSkins(resolve(root, "skins"))) pool.set(id, skin);
  return pool;
}

export function readActiveSkin(root: string, dataDir: string): SkinManifest | null {
  try {
    const pick = readJsonFile<SkinPickFile>(join(dataDir, "skin-pick.json"))?.skin;
    const configSkin = loadConfig(resolve(root, "config", CONFIG_FILENAME)).config.identity.skin;
    const ids = parseSkinIds(pick?.trim() || configSkin || "default");
    if (ids.length === 0) return null;
    const pool = loadSkinPool(root);
    const base = pool.get(ids[0]!);
    if (!base) return null;
    const layers = ids
      .slice(1)
      .map((id) => pool.get(id))
      .filter((s): s is SkinManifest => Boolean(s));
    return mixSkins(base, ...layers);
  } catch {
    return null;
  }
}

/** The agent's own skin id — config identity.agentSkin (default "default"). */
export function agentSkinId(root: string): string {
  try {
    return loadConfig(resolve(root, "config", CONFIG_FILENAME)).config.identity.agentSkin || "default";
  } catch {
    return "default";
  }
}

/** The TTS pronunciation aliases — config identity.pronunciations (default: none). */
export function readPronunciations(root: string): Array<{ written: string; spoken: string }> {
  try {
    const list = loadConfig(resolve(root, "config", CONFIG_FILENAME)).config.identity.pronunciations;
    if (!Array.isArray(list)) return [];
    return list.filter((a) => a && typeof a.written === "string" && a.written && typeof a.spoken === "string");
  } catch {
    return [];
  }
}

/**
 * THE VOICE THE MAC SPEAKS THE AGENT'S LINES IN — the same skin voice block
 * the Mac app's `Wire.say` picks (`agentSkinForWire()?.voice ?? activeSkin.voice`):
 * the agent's own skin while the agent is on (`<data>/agent-pick.json`), else
 * the active skin's. Null when no skin resolves or names no voice.
 */
export function readAgentVoice(root: string, dataDir: string): SkinManifest["voice"] | null {
  try {
    const agentPick = readJsonFile<{ enabled?: boolean }>(join(dataDir, "agent-pick.json"));
    if (agentPick?.enabled !== false) {
      const agent = loadSkinPool(root).get(agentSkinId(root))?.voice;
      if (agent) return agent;
    }
    return readActiveSkin(root, dataDir)?.voice ?? null;
  } catch {
    return null;
  }
}

export interface SuitFiles {
  live: LiveFile | null;
  agent: AgentFile | null;
  timings: TimingsFile | null;
  mute: MuteFile | null;
  /** `<data>/audio/level.json` — the live audio level (0…1), or null when none was written */
  level: LevelFile | null;
  /** `<data>/lens.json` — the lens focus (0 far … 1 near), or null when none was written */
  focus: LensFocusFile | null;
  /** the wire's `state` answer, or null when the socket did not answer */
  wire: WireState | null;
  /** `<data>/replies.jsonl` — the agent's device-addressed lines (duplex) */
  replies?: LinkReply[] | null;
  /** `<data>/screen.json` — the modifiable phone screen spec, or null (default screen) */
  screen?: ScreenSpec | null;
}

export type SuitStateLabel = "speaking" | "working" | "muted" | "listening";

/**
 * ONE CHAT BUBBLE as the phone sees it (the wearer taps any bubble — the
 * live one or one said earlier — and edits its
 * text; `POST /edit` corrects the row on both ends). The `key` is the row's
 * identity on both ends: `<at>|<sourceId>`.
 */
export interface LinkMessage {
  key: string;
  at: string;
  sourceId: string;
  speaker: string | null;
  /** agent | microphone | device | … — the row's own kind (agent rows are the suit's lines) */
  sourceKind?: string;
  text: string;
  device?: TranscriptDevice | null;
  /** the wearer's correction: the STT original and when it was edited */
  edited?: { at: string; original: string } | null;
  /**
   * THE ROW'S OWN END INSTANT (`endedAt`, else its `at`): the instant an agent
   * row's `askAt` names when it answers this utterance (the phone shows the
   * wearer's ask above the agent's speech bubble, so it needs the ask row to
   * quote it above the reply).
   */
  endedAt?: string | null;
  /** an agent row: the ask instant it answers (the first of `askAts`) */
  askAt?: string | null;
  /** an agent row: every ask instant that caused it */
  askAts?: string[] | null;
}

/** The loose row shape both feeds share when read off disk. */
type MessageRow = {
  at?: string;
  sourceId?: string;
  sourceKind?: string;
  startedAt?: string;
  endedAt?: string;
  speaker?: string;
  text?: string;
  interim?: boolean;
  echo?: boolean;
  device?: TranscriptDevice;
  edited?: TranscriptEdit;
  askAt?: string;
  askAts?: string[];
};

const LINK_MESSAGES_LIMIT = 24;

/** The recent chat bubbles for the phone, oldest first (interims + echo rows left out). */
export function linkMessages(
  live: TranscriptEntry[] | undefined,
  agent: AgentFile["entries"] = []
): LinkMessage[] {
  const rows: MessageRow[] = [
    ...((Array.isArray(live) ? live : []) as MessageRow[]),
    ...((Array.isArray(agent) ? agent : []) as MessageRow[]),
  ]
    .filter((e) => e && e.interim !== true && e.echo !== true && typeof e.text === "string")
    .sort((a, b) => {
      const am = Date.parse(a.startedAt ?? a.at ?? "") || 0;
      const bm = Date.parse(b.startedAt ?? b.at ?? "") || 0;
      return am !== bm ? am - bm : (Date.parse(a.at ?? "") || 0) - (Date.parse(b.at ?? "") || 0);
    });
  return rows.slice(-LINK_MESSAGES_LIMIT).map((e) => ({
    key: `${e.at ?? ""}|${e.sourceId ?? ""}`,
    at: e.at ?? "",
    sourceId: e.sourceId ?? "",
    speaker: e.speaker ?? null,
    sourceKind: e.sourceKind,
    text: e.text ?? "",
    device: e.device ?? null,
    edited: e.edited ? { at: e.edited.at, original: e.edited.original } : null,
    endedAt: e.endedAt ?? null,
    askAt: e.askAt ?? null,
    askAts: Array.isArray(e.askAts) && e.askAts.length ? e.askAts : null,
  }));
}

export interface LinkState {
  at: string;
  version: string;
  /** the Mac — the device the phone is connected to */
  host: LinkDevice;
  devices: LinkDevice[];
  suit: {
    muted: boolean;
    speaking: boolean;
    state: SuitStateLabel;
    seat: string | null;
    agentName: string;
    /** the agent's own newest spoken line */
    lastLine: { at: string; speaker: string | null; text: string; device?: TranscriptDevice | null; edited?: { at: string; original: string } | null } | null;
    /** the room's newest line (what someone just said) */
    liveLine: { at: string; speaker: string | null; text: string; device?: TranscriptDevice | null; edited?: { at: string; original: string } | null } | null;
    /**
     * THE AGENT'S NEWEST REPLY ADDRESSED TO THE ASKING DEVICE (duplex)
     * — from `<data>/replies.jsonl` (`POST /reply`); `GET /state?id=<deviceId>`
     * picks the newest reply for that device (or "*" = all). Null when none.
     */
    reply: LinkReply | null;
    /**
     * THE DEVICE'S RECENT REPLIES, oldest first — the same record as `reply`
     * plus the ones before it (`latestRepliesFor`, bounded). The phone queues
     * them and speaks them one line at a time in order (one line finishes
     * before the next one plays).
     */
    replies: LinkReply[];
  };
  working: {
    count: number;
    items: Array<{ code: string; text: string; detail: string; priority: string }>;
  };
  queue: { waiting: number; running: number; utterances: number } | null;
  /** the live audio level 0…1 the skin's face reacts to; 0 when the feed is absent or stale */
  level: number;
  /** the lens focus / camera proximity 0…1 the HAL lens face reacts to; 0.5 when the feed is absent */
  focus: number;
  /** the Mac's active skin (palette + per-state ink), or null when none resolved */
  skin: LinkSkin | null;
  /**
   * THE VOICE THE MAC SPEAKS THE AGENT'S LINES IN (the same skin voice block
   * `Wire.say` uses — been `say` / rate / pitch, or a bridge voice id), or
   * null. The phone asks the Mac to render the line (`GET /speak`) so it hears
   * the SAME voice; this record is the phone's fallback for its own AVSpeech.
   */
  voice: SkinVoice | null;
  /** the modifiable phone screen spec (`<data>/screen.json`, else DEFAULT_SCREEN) */
  screen: ScreenSpec;
  /** the recent chat bubbles (oldest first) — what the phone's chat list draws and edits */
  messages: LinkMessage[];
}

function readJsonFile<T>(path: string): T | null {
  try {
    if (!existsSync(path)) return null;
    return JSON.parse(readFileSync(path, "utf8")) as T;
  } catch {
    return null;
  }
}

/** The file the agent writes to customise the iOS widget: `<data>/widget.js` (a JS `render(input)` returning the view spec). */
export const WIDGET_SCRIPT_FILENAME = "widget.js";

/**
 * The agent-written widget script for the iOS widget (`<data>/widget.js`), or
 * null when there is none. The link only SERVES the text — the phone runs it
 * in JavaScriptCore inside the widget extension (the SkysuitWidget renderer).
 */
export function readWidgetScript(dataDir: string): string | null {
  try {
    const path = join(dataDir, WIDGET_SCRIPT_FILENAME);
    if (!existsSync(path)) return null;
    const text = readFileSync(path, "utf8");
    return text.trim().length > 0 ? text : null;
  } catch {
    return null;
  }
}

/** Read the four suit files (+ the wire's state) from one data dir. Missing files are null, never an error. */
export function readSuitFiles(dataDir: string, wire: WireState | null = null): SuitFiles {
  return {
    live: readJsonFile<LiveFile>(join(dataDir, "transcript", "live.json")),
    agent: readJsonFile<AgentFile>(join(dataDir, "transcript", "agent.json")),
    timings: readJsonFile<TimingsFile>(join(dataDir, "timings.json")),
    mute: readJsonFile<MuteFile>(join(dataDir, "mute.json")),
    level: readJsonFile<LevelFile>(join(dataDir, "audio", "level.json")),
    focus: readJsonFile<LensFocusFile>(join(dataDir, "lens.json")),
    wire,
    replies: readReplies(dataDir),
    screen: readScreen(dataDir),
  };
}

function lastEntry<T>(list: T[] | undefined): T | null {
  if (!Array.isArray(list) || list.length === 0) return null;
  return list[list.length - 1] ?? null;
}

/**
 * Compose the link state out of the files. Pure (no fs, no clock) so the test
 * can hand it fixtures; the server passes `now` and the device list.
 */
export function composeLinkState(input: {
  at: Date;
  files: SuitFiles;
  host: LinkDevice;
  devices: LinkDevice[];
  /** the Mac's active skin (`readActiveSkin`), or null */
  skin?: SkinManifest | null;
  /** the Mac's voice for the agent's lines (`readAgentVoice`), or null */
  voice?: SkinVoice | null;
  /** the asking device id (`GET /state?id=`): picks the reply addressed to it */
  device?: string;
}): LinkState {
  const { files, host, devices } = input;
  const atIso = input.at.toISOString();
  const wire = files.wire as (WireState & { agent?: { name?: string; speaking?: boolean } }) | null;

  const muted = files.mute?.muted === true;
  const speaking = wire?.agent?.speaking === true;

  const workingItems = (files.timings?.working?.items ?? []).map((item) => ({
    code: item.code ?? "",
    text: item.text ?? "",
    detail: item.detail ?? item.short ?? "",
    priority: item.priority ?? "",
  }));
  const workingCount = files.timings?.working?.count ?? workingItems.length;

  const live = lastEntry(files.live?.entries);
  const agentLine = lastEntry(files.agent?.entries);

  let state: SuitStateLabel = "listening";
  if (speaking) state = "speaking";
  else if (workingCount > 0) state = "working";
  else if (muted) state = "muted";

  const queue = files.timings?.queue ?? null;

  return {
    at: atIso,
    version: String(wire?.version ?? ""),
    host,
    devices,
    skin: input.skin ? resolveLinkSkin(input.skin) : null,
    voice: input.voice ?? null,
    screen: files.screen ?? DEFAULT_SCREEN,
    level: freshLevel(files.level, input.at),
    focus: linkFocus(files.focus),
    suit: {
      muted,
      speaking,
      state,
      seat: wire?.seat ?? null,
      agentName: wire?.agent?.name ?? "Skysuit",
      lastLine: agentLine
        ? {
            at: agentLine.at ?? "",
            speaker: agentLine.speaker ?? null,
            text: agentLine.text ?? "",
            device: agentLine.device ?? null,
            edited: agentLine.edited ? { at: agentLine.edited.at, original: agentLine.edited.original } : null,
          }
        : null,
      liveLine: live
        ? {
            at: live.at ?? "",
            speaker: live.speaker ?? null,
            text: live.text ?? "",
            device: live.device ?? null,
            edited: live.edited ? { at: live.edited.at, original: live.edited.original } : null,
          }
        : null,
      reply: latestReplyFor(files.replies ?? [], input.device),
      replies: latestRepliesFor(files.replies ?? [], input.device),
    },
    messages: linkMessages(files.live?.entries, files.agent?.entries),
    working: { count: workingCount, items: workingItems },
    queue: queue
      ? {
          waiting: queue.waiting ?? 0,
          running: queue.running ?? 0,
          utterances: queue.utterances ?? 0,
        }
      : null,
  };
}
