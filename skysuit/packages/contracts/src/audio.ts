/**
 * Multiparty from v1: audio from inside the computer, a video playing, music,
 * several people having a conversation.
 */
export type AudioSourceKind = "microphone" | "system" | "media" | "device";

export interface AudioSource {
  id: string;
  kind: AudioSourceKind;
  label: string;
}

export interface AudioChunk {
  sourceId: string;
  /** 16-bit PCM, mono, at sampleRate */
  pcm: Int16Array;
  sampleRate: number;
  /** ISO instant the chunk began */
  at: string;
}

/**
 * THE DEVICE A LINE BELONGS TO — the face the suit is worn on (iOS duplex:
 * the suit marks which device a line came from, so the agent can respond on
 * the right device). For a wearer utterance it is the device it was spoken on;
 * for an agent line it is the device the reply is FOR (absent = every face).
 * The ids are the device registry's (`<data>/devices.json`): `mac-<host>` for
 * the Mac the suit runs on, `ios-<id>` for a phone on the link door.
 */
export interface TranscriptDevice {
  id: string;
  /** the device's own name at the time (e.g. "iPhone 18 Pro", "my-macbook") */
  name?: string;
  /** host = the Mac running the suit; companion = a phone on the link door */
  role?: "host" | "companion" | string;
  platform?: string;
}

export interface SpeakerSegment {
  speaker: string;
  sourceId: string;
  startedAt: string;
  endedAt: string;
  text?: string;
}

/** Voice separation / diarization — the v1 seam; no implementation in the scaffold. */
export interface Diarizer {
  id: string;
  /** consume chunks and emit who-spoke-when segments */
  feed(chunk: AudioChunk): Promise<SpeakerSegment[]>;
}

/** What a capture backend must supply (ScreenCaptureKit / CoreAudio in the Mac app). */
export interface AudioCapture {
  available(): Promise<AudioSource[]>;
  start(sourceId: string, onChunk: (chunk: AudioChunk) => void): Promise<() => void>;
}

/**
 * `<data>/audio/spool/sources.json` — the app → listener transport today is
 * THE SPOOL (a plain directory contract, before the wire card): this manifest
 * plus `<data>/audio/spool/<sourceId>/<seq>@<epochMs>.pcm` (raw little-endian
 * Int16 PCM, mono, `sampleRate` = 16 kHz). The Mac app's capture backend writes
 * chunks atomically (tmp → rename); the listener's `SpoolAudioCapture` reads
 * and deletes them in name order.
 */
export interface SpoolSourceManifest {
  /** ISO instant the manifest was written */
  at: string;
  /** sample rate of every chunk in this spool (16000) */
  sampleRate: number;
  sources: AudioSource[];
}

/**
 * What an ASR engine supplies (hear the room): a WAV buffer in, text out.
 * Implementations: WhisperCliAsr (local whisper.cpp binary),
 * OpenAiCompatibleAsr (WhisperLiveKit / any OpenAI-compatible
 * /v1/audio/transcriptions endpoint).
 */
export interface AsrEngine {
  readonly id: string;
  /**
   * Transcribe one WAV. `interim: true` marks a live partial caption (the
   * utterance is still open): an engine may DROP it while it is busy — a
   * partial queued behind a slow transcription is stale by the time it runs,
   * and the closed utterance's final carries the words anyway.
   */
  transcribe(wav: Uint8Array, options?: { language?: string; interim?: boolean }): Promise<AsrResult>;
}

export interface AsrResult {
  text: string;
  language?: string;
}

/**
 * The agent's mark on an utterance — what the live-transcript bubble
 * highlights (the utterances the agent wants to take action on). Set by an
 * `Addresser` when the utterance lands,
 * or later by the agent itself (a dated ledger state, never a rewrite of the
 * words heard).
 */
export interface TranscriptMark {
  /** true — the agent will act on this utterance; false — heard, not acted on */
  act: boolean;
  /**
   * true — the agent ACKNOWLEDGED this utterance: it took what was said into
   * account but will NOT act on it (e.g. the wearer says "never mind"). The
   * row reads ACKNOWLEDGED instead of WILL ACT, never accented. Paired with
   * `act: false`.
   */
  acknowledged?: boolean;
  /** who decided (e.g. "name", "agent") */
  by: string;
  /** one short reason, when there is one */
  reason?: string;
  /** ISO instant the mark was set */
  at: string;
}

/** One dated transcript entry — what was heard, from which source, when. */
/** The enrolled-voiceprint verdict on one microphone utterance. */
export interface VoiceprintMatch {
  /** the log-likelihood ratio of the utterance's frames (wearer model vs generic speech); higher = more like the wearer */
  score: number;
  /** true — the enrolled wearer's voice; false — not the wearer's voice */
  match: boolean;
}

export interface TranscriptEntry {
  /** ISO instant the entry was recorded (transcribed) */
  at: string;
  /**
   * The short message id a row can be named by (every chat message has an id
   * the wearer can refer to by voice, e.g. "message ABC XYZ123"). NOT stored
   * in the feed: every reader computes it from the
   * utterance's own identity (`startedAt|sourceId`) — the wire `ledger` adds it
   * to each entry it returns, and the Mac app's `TranscriptFeed.messageId` is
   * the one implementation.
   */
  id?: string;
  sourceId: string;
  sourceKind: AudioSourceKind;
  /** ISO instants of the utterance itself */
  startedAt: string;
  endedAt: string;
  /** the diarized speaker, when a diarizer named one */
  speaker?: string;
  /** every speaker a diarizer named over the utterance (multiparty) */
  speakers?: string[];
  /**
   * THE VOICEPRINT'S ANSWER for a microphone utterance (the suit knows when
   * the wearer is speaking; any voice that is not the wearer's is marked on
   * screen as such, so it is not instantly acted upon): the
   * log-likelihood ratio of the utterance's frames (wearer model vs generic
   * speech) and whether it cleared the profile's threshold. When present,
   * `speaker` is the profile's label (`<name>` for a match, `not <name>`
   * otherwise) and a non-match is never marked will-act and never routed.
   */
  voiceprint?: VoiceprintMatch;
  text: string;
  /** the agent's mark — will it act on this utterance? */
  mark?: TranscriptMark;
  /**
   * THE DEVICE THIS LINE BELONGS TO (iOS duplex): for
   * a wearer utterance, where it was spoken (a phone's `POST /say` on the link
   * door — `sourceKind: "device"`); for an agent line, the device the reply
   * is addressed to (absent = every face). Stamped by the link.
   */
  device?: TranscriptDevice;
  /**
   * true — this microphone utterance is the suit's OWN spoken audio heard back
   * through the mic (an echo of what we just said out loud, not the wearer's
   * own words). It is not just ignored but marked as echo: shown in debug,
   * never shown as microphone input. The listener sets
   * it by matching the utterance against the spoken log (the words the suit
   * itself played, `<data>/transcript/spoken.jsonl`); an echo row is never
   * addressed, never marked will-act, and the agent is told it is an echo.
   */
  echo?: boolean;
  /** the spoken line this utterance echoed — `at` of its spoken-log entry (ISO instant) */
  echoOf?: string;
  /**
   * THE NON-SPEECH EVENT this row is — something that HAPPENED (a cough),
   * not something the wearer said; shown as an event, like `*cough*`.
   * The listener stamps it on a mic utterance that is only a stage direction
   * (`skysuit/packages/audio/src/events.ts`; e.g. `"cough"` for `*cough*` /
   * `*c ough *`); the panel draws the row as `*cough*` in dim italic ink and
   * the agent never routes a pure sound as a request.
   */
  event?: string;
  /**
   * true — a LIVE partial caption of an utterance still in progress (the
   * listener re-transcribes the open buffer while the speaker is talking and
   * upserts this entry into the live feed; the closed utterance's final entry
   * replaces it). Interim entries are never appended to the dated store and
   * carry no mark.
   */
  interim?: boolean;
  /**
   * true — this row was put on screen as TEXT ONLY: shown in the chat history
   * without being spoken (the suit's wire `say {speak: false}`), drawn
   * slightly differently so it is clear it was not said out loud. The panel
   * draws it with a dashed outline, a faint accent wash and a TEXT tag.
   */
  textOnly?: boolean;
  /**
   * THE ASK THIS ROW ANSWERS (ISO instant): when the ask was raised — the
   * wearer's utterance end (`endedAt` of the mic row the run was given). The
   * wire `say {askAt}` stamps it on the agent row, so the panel can draw the
   * TURN TIME next to the agent's message: how long from the ask to the reply
   * landing, spoken or text-only. Optional: a row with no `askAt` shows
   * no badge.
   */
  askAt?: string;
  /**
   * ALL THE ASKS THIS REPLY ANSWERS (ISO instants): one per original message
   * that caused the reply — a run answering several sentences of one ask
   * stamps each. The panel shows, to the left of the reply (voiced or not),
   * the original message or messages that caused it, at the same height, as
   * context for what the reply responds to. The wire
   * `say {askAts}` stamps the list; `askAt` is the first of them.
   */
  askAts?: string[];
  /**
   * THE SPEECH RECEIPT on a SPOKEN agent row: if the agent is cut off (not by
   * its own echo) the row is marked, so both the wearer and the agent know
   * exactly what was said and what wasn't (karaoke on both ends). How the
   * line ended: "complete" (the voice read it to the end) or "cut" (stopped early — a `wire stop`, or the app went away mid-line).
   * Absent while the row is queued or being said.
   */
  speech?: "complete" | "cut" | string;
  /** how many ms of the line's audio actually played */
  speechMs?: number;
  /**
   * index of the last display word the karaoke reached
   * (`TranscriptInkMath.words(text)` indexing) on a cut row — the exact word
   * the voice got to. The durable record of every spoken line's outcome is
   * `<data>/transcript/receipts.jsonl` (the `receipts` wire method).
   */
  cutWord?: number;
  /**
   * THE LANGUAGE THIS UTTERANCE WAS SPOKEN IN — a Whisper/ISO code like `he`
   * or `en` (shown on non-English rows only; a right-to-left language such as
   * Hebrew is drawn RTL). The listener stamps it from the ASR result
   * when the engine reports one, else from the script of the text
   * (`skysuit/packages/audio/src/language.ts`); the Mac app's panel tags a non-English
   * row with it and draws an RTL language right-to-left.
   */
  language?: string;
  /**
   * THE WEARER'S CORRECTION on this row: the wearer can click a live or
   * earlier chat bubble and edit its text; the change is shown to both the
   * wearer and the agent, and the corrections can later help improve STT.
   * When the wearer edits a
   * bubble (`POST /edit` on the link door), `text` becomes the corrected words
   * and this carries what STT caught. `original` is the FIRST STT text (a
   * second edit keeps the first original). Both ends read the same `text`.
   */
  edited?: TranscriptEdit;
}

/** One wearer edit of a transcript row: the corrected words live in `text`, this is the STT original. */
export interface TranscriptEdit {
  /** the words as STT caught them (the row's original text) */
  original: string;
  /** ISO instant the edit was made */
  at: string;
  /** who corrected it (e.g. the device id that made the tap, or "wearer") */
  by?: string;
}

/**
 * `<data>/transcript/corrections.jsonl` — THE STT-CORRECTION CORPUS: one JSON
 * line per wearer edit of a transcript row, the recognised text against the
 * corrected one (material for improving STT over time).
 * Append-only; the row itself carries the corrected `text` + `edited`.
 */
export interface TranscriptCorrection {
  /** the row's own `at` (its identity with `sourceId`) */
  at: string;
  sourceId: string;
  startedAt: string;
  endedAt: string;
  /** what STT produced (the FIRST original, on repeated edits too) */
  original: string;
  /** what the wearer corrected it to */
  corrected: string;
  /** ISO instant of this edit */
  editedAt: string;
  /** who made the edit */
  by?: string;
  device?: TranscriptDevice;
  language?: string;
}

/**
 * `<data>/transcript/receipts.jsonl` — THE SPEECH RECEIPT:
 * one JSON line per spoken line's outcome. The karaoke on the SPEAKER'S end:
 * `complete`, or `cut` at `word` with the words said (`spokenText`) and the
 * words never said (`unspokenText`).
 */
export interface SpeechReceipt {
  /** the row's short id (TranscriptFeed.messageId) */
  id: string;
  /** ISO instant the line's speech started */
  at: string;
  /** ISO instant it ended (or was cut) */
  endedAt: string;
  /** "complete" · "cut" */
  state: "complete" | "cut" | string;
  text: string;
  durationMs?: number;
  playedMs?: number;
  /** index of the last display word the karaoke reached */
  word?: number;
  spokenWords?: number;
  totalWords: number;
  spokenText?: string;
  unspokenText?: string;
  /** what cut it, when not a plain finish: "stop" · "app-quit" */
  reason?: string;
  agent?: boolean;
  speaker?: string;
}

/**
 * The live-transcript feed the suit's bubble reads (one JSON file in the
 * transcript dir, `<data>/transcript/live.json`): the newest entries, oldest
 * first, bounded to a ring.
 */
export interface LiveTranscriptFeed {
  /** ISO instant the feed was written */
  at: string;
  entries: TranscriptEntry[];
}

/**
 * The live audio-level feed the skin reacts to (one JSON file,
 * `<data>/audio/level.json`): a 0…1 level published by the audio stack while
 * it hears something. The Mac app paints the active skin's face from it —
 * HAL 9000's ring swells and the centre glow flickers with the level.
 * A stale file reads as silence.
 */
export interface AudioLevelFeed {
  /** ISO instant the level was written */
  at: string;
  /** 0 (silence) … 1 (loud) */
  level: number;
  /** the source the level came from, when known */
  sourceId?: string;
}
