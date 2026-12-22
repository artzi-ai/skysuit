/**
 * The dynamic asset: a skin is not a dumb palette — it carries looks, states, actions and
 * behaviours; both users and agents can author them, and they can be
 * swapped and mixed in realtime.
 */
export interface SkinAction {
  id: string;
  label: string;
  /** a named state or tool this action hands to */
  when?: string;
  run?: string;
}

export interface SkinState {
  /** state name → look tokens (CSS-ish colour keys, sprite ids, motion ids) */
  look: Record<string, string>;
}

export interface SkinBehaviour {
  id: string;
  description: string;
  /** free-form, skin-owned parameters — the harness never interprets them */
  params?: Record<string, unknown>;
}

/**
 * How the suit SOUNDS when it wears this skin — read by the host's
 * `voice.speak` (macOS `say`). Every field is optional: a skin with no voice
 * (or no field set) speaks in the host's default voice.
 */
export interface SkinVoice {
  /**
   * how the voice is produced: `"say"` (macOS `say`, the default), `"chatterbox"`
   * (a local Chatterbox TTS server at `url`) or `"bridge"` (a local voice
   * bridge, `POST <url>/say {text, voice}` → WAV — Piper/Kokoro, sub-second;
   * the faster choice when Chatterbox is too slow).
   */
  engine?: "say" | "chatterbox" | "bridge";
  /** macOS `say` voice name — `say -v '?'` lists them (e.g. "Samantha") */
  say?: string;
  /** `say` speaking rate in words per minute (`say -r`), e.g. 205 */
  rate?: number;
  /** pitch base for `say`'s `[[pbas N]]` speech command — higher = girly */
  pitch?: number;
  /** voice id for `engine: "bridge"` — the bridge's `/voices` lists them (e.g. `en_US-ryan-high`) */
  voice?: string;
  /** HTTP endpoint for `engine: "chatterbox"` (default http://127.0.0.1:10301) or `"bridge"` (default http://127.0.0.1:8991) */
  url?: string;
}

/**
 * The avatar SLOT — the square the skin's face is drawn in at the top-centre
 * of the screen (the lens panel's inner box, `MuteBubblePanel.lensFrame`).
 * Each skin can define its own slot width.
 */
export interface SkinSlot {
  /**
   * The slot's width: a positive number in points, or `"notch"` = the
   * screen's full notch width (device-independent — what the connected-to-
   * notch skins use). Omitted = the default lens, half the notch width.
   */
  width?: number | "notch";
  /**
   * How many times the resolved width the slot is (default 1). A wide face
   * — the notch-wings artwork spans 5.38 notch widths — asks
   * for `{ "width": "notch", "span": 5.38 }`: the slot is that wide and (for
   * a `face.image` skin) as tall as the artwork's own aspect.
   */
  span?: number;
}

/**
 * The skin's own FACE ARTWORK — the exact image, not a drawn
 * reconstruction. `image` is a file inside the skin's own directory (PNG,
 * RGBA — transparent around the glyph). The Mac app draws it aspect-fit in the
 * slot and layers the state glow on top; a skin with no `face` keeps its
 * drawn face (the `behaviours` families in `SkinGlyph`).
 */
export interface SkinFace {
  /** image file name inside the skin's directory (e.g. "face.png") */
  image: string;
  /**
   * Optional PER-STATE artwork overrides: state name
   * ("idle" | "listening" | "thinking" | "acting") → an image file inside the
   * skin's own directory, drawn instead of `image` for that state. `image`
   * stays the fallback (and the idle artwork when there is no "idle" entry).
   */
  states?: Record<string, string>;
  /** optional resting artwork drawn while the suit is idle (falls back to `image`) */
  idle?: string;
  /**
   * The resting (`idle`) artwork's own width in notch widths (e.g.
   * the expanded pod scaled down ~50% — `slot.span` 0.94 — while the
   * compact tab stays notch-wide). Omitted = the resting artwork is drawn at
   * the awake artwork's own scale (`idle`/`image` pixel ratio).
   */
  idleSpan?: number;
  /**
   * Whether the resting/awake pair EXPANDS (default `true`): an expandable
   * variant that grows into the full design when active, or a compact,
   * notch-like variant that never expands but still becomes active.
   * `false` = the compact-only variant: the face stays the resting artwork in
   * every state, and the under-light still becomes the active pickup.
   */
  expand?: boolean;
}

export interface SkinManifest {
  /** stable id, matched to the directory name when loaded from disk */
  id: string;
  name: string;
  version: string;
  description?: string;
  /** colour and token vocabulary this skin defines; another skin may mix over it */
  palette: Record<string, string>;
  states?: Record<string, SkinState>;
  actions?: SkinAction[];
  behaviours?: SkinBehaviour[];
  /** the skin's voice — a mix takes the last layer that names one */
  voice?: SkinVoice;
  /** the skin's own avatar slot width — a mix takes the last layer that names one */
  slot?: SkinSlot;
  /** the skin's own face artwork — a mix takes the last layer that names one */
  face?: SkinFace;
}
