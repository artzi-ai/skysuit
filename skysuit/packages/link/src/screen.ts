import { existsSync, readFileSync } from "node:fs";
import { join } from "node:path";

/**
 * THE SCREEN SPEC — what the iPhone's main screen draws, written on the Mac.
 *
 * The app's main screen starts as just the avatar centred, with a small row of
 * toggles (Chat · Timings · Mic · Device vision · Camera per camera), and the
 * screen itself is MODIFIABLE —
 * "add a button next to the avatar that mutes only the mic" is a node in this
 * JSON, not a rebuild.
 *
 * The spec lives in `<data>/screen.json` (written by the agent / a tick, read
 * on every `/state` poll and carried as `screen`), so editing the file changes
 * the phone on its next 250 ms poll — no rebuild, no reinstall. Missing or
 * malformed file → `DEFAULT_SCREEN` (the avatar-only main screen).
 *
 * Vocabulary (fixed on the phone — the iOS companion app is kept outside this repo for now):
 *   avatar — the skin's live face, centred; may carry a toggle's `action`
 *            (+ `mic`/`camera`/`target`) so TAPPING THE AVATAR flips it — the
 *            default is the iPhone's own mic (`action: "mic", mic: "phone"`):
 *            clicking the agent avatar toggles the iPhone mic
 *   toggle — a chip: `action: "panel"` shows/hides the panel named `target`;
 *            `action: "mic" | "vision" | "camera"` is a suit control (a camera
 *            toggle names its camera in `camera`: front · back · mac; a mic
 *            toggle names WHICH microphone in `mic`: mac = the suit's mic on the
 *            Mac, phone = this iPhone's own microphone — the two are SEPARATE)
 *   panel  — a content block: `target: "chat"` (reply · said · composer · room)
 *            or `"timings"` (working · devices)
 *   text   — a literal line (`text`)
 *   waveform — the skin's live voice waveform: a skinnable element drawn from
 *            the skin's `states.listening.look.wave` token (bars · line ·
 *            dots), moving with the speaker's level — the phone's own mic
 *            when it is listening, else the Mac's audio level
 */
export interface ScreenNode {
  id: string;
  kind: "avatar" | "toggle" | "panel" | "text" | "waveform";
  /** the chip's label (toggle) — e.g. "Chat", "Camera front" */
  label?: string;
  /** what a toggle does: panel | mic | vision | camera */
  action?: string;
  /** the panel a "panel" toggle shows, and what a `panel` node draws */
  target?: string;
  /** which camera a camera toggle is for: front | back | mac */
  camera?: string;
  /** which microphone a mic toggle controls: mac (the suit, default) | phone (this iPhone) */
  mic?: string;
  /** literal line for a `text` node */
  text?: string;
}

export interface ScreenSpec {
  id: string;
  nodes: ScreenNode[];
}

export const SCREEN_FILENAME = "screen.json";

const KINDS = new Set(["avatar", "toggle", "panel", "text", "waveform"]);

/**
 * The default main screen: the avatar, its skinnable voice waveform, and the
 * toggle row.
 */
export const DEFAULT_SCREEN: ScreenSpec = {
  id: "main-avatar",
  nodes: [
    { id: "avatar", kind: "avatar", action: "mic", mic: "phone" },
    { id: "waveform", kind: "waveform" },
    { id: "chat", kind: "toggle", label: "Chat", action: "panel", target: "chat" },
    { id: "timings", kind: "toggle", label: "Timings", action: "panel", target: "timings" },
    { id: "mic-mac", kind: "toggle", label: "Mac mic", action: "mic", mic: "mac" },
    { id: "mic-phone", kind: "toggle", label: "iPhone mic", action: "mic", mic: "phone" },
    { id: "vision", kind: "toggle", label: "Device vision", action: "vision" },
    { id: "camera-front", kind: "toggle", label: "Camera front", action: "camera", camera: "front" },
    { id: "camera-back", kind: "toggle", label: "Camera back", action: "camera", camera: "back" },
    { id: "camera-mac", kind: "toggle", label: "Mac camera", action: "camera", camera: "mac" },
    { id: "chat-panel", kind: "panel", target: "chat" },
    { id: "timings-panel", kind: "panel", target: "timings" },
  ],
};

/**
 * The screen spec from `<data>/screen.json`, or `DEFAULT_SCREEN` when the file
 * is absent / unreadable / carries no valid node. One bad node is dropped; a
 * file with no valid node at all is the default, never an empty screen.
 */
export function readScreen(dataDir: string): ScreenSpec {
  try {
    const path = join(dataDir, SCREEN_FILENAME);
    if (!existsSync(path)) return DEFAULT_SCREEN;
    const raw = JSON.parse(readFileSync(path, "utf8")) as { id?: unknown; nodes?: unknown };
    if (!Array.isArray(raw.nodes)) return DEFAULT_SCREEN;
    const nodes: ScreenNode[] = [];
    for (const item of raw.nodes) {
      if (typeof item !== "object" || item === null) continue;
      const n = item as Record<string, unknown>;
      if (typeof n.id !== "string" || !n.id || typeof n.kind !== "string" || !KINDS.has(n.kind)) continue;
      const node: ScreenNode = { id: n.id, kind: n.kind as ScreenNode["kind"] };
      if (typeof n.label === "string") node.label = n.label;
      if (typeof n.action === "string") node.action = n.action;
      if (typeof n.target === "string") node.target = n.target;
      if (typeof n.camera === "string") node.camera = n.camera;
      if (typeof n.mic === "string") node.mic = n.mic;
      if (typeof n.text === "string") node.text = n.text;
      nodes.push(node);
    }
    if (nodes.length === 0) return DEFAULT_SCREEN;
    return { id: typeof raw.id === "string" && raw.id ? raw.id : "screen", nodes };
  } catch {
    return DEFAULT_SCREEN;
  }
}
