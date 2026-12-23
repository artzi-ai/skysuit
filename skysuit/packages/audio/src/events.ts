import type { TranscriptEntry } from "@skysuit/contracts";

/**
 * NON-SPEECH EVENTS: a cough on screen should not look like something the
 * wearer said, but like something that happened — *coughing*, in asterisks.
 *
 * A cough is not a word the wearer SAID — it is something that HAPPENED.
 * Whisper writes such a sound as a stage direction in asterisks or
 * parentheses ("*cough*", "*coughing*", "(coughs)"); its own split of one
 * cough has come out as `*cough* *c ough *`. This classifier names
 * the sound and stamps `event: "<kind>"` on the mic row so the screen draws
 * it as an event (dim italic *cough*), never as a mic speech row — and a
 * pure sound is never routed as a request.
 */

export type NonSpeechKind = "cough" | "sigh" | "laugh" | "sniff" | "sneeze" | "yawn";

/** One sound word (ASR spelling) → its canonical event name. */
const SOUND_WORDS: Record<string, NonSpeechKind> = {
  cough: "cough",
  coughs: "cough",
  coughed: "cough",
  coughing: "cough",
  sigh: "sigh",
  sighs: "sigh",
  sighed: "sigh",
  sighing: "sigh",
  laugh: "laugh",
  laughs: "laugh",
  laughed: "laugh",
  laughing: "laugh",
  chuckle: "laugh",
  chuckles: "laugh",
  chuckling: "laugh",
  giggle: "laugh",
  giggles: "laugh",
  giggling: "laugh",
  sniff: "sniff",
  sniffs: "sniff",
  sniffing: "sniff",
  sneeze: "sneeze",
  sneezes: "sneeze",
  sneezed: "sneeze",
  sneezing: "sneeze",
  yawn: "yawn",
  yawns: "yawn",
  yawning: "yawn",
};

/**
 * The sound one stage-direction marker (or a bare run of sound words) names,
 * or null when it is words. Whitespace inside is dropped first: the ASR split
 * "c ough" and "coug hing" both read as one cough.
 */
export function soundKind(text: string): NonSpeechKind | null {
  const compact = text.toLowerCase().replace(/[^a-z]/g, "");
  if (compact && SOUND_WORDS[compact]) return SOUND_WORDS[compact]!;
  const words = text.toLowerCase().split(/[^a-z]+/).filter(Boolean);
  if (!words.length) return null;
  const kinds = new Set<NonSpeechKind>();
  for (const w of words) {
    const hit = SOUND_WORDS[w];
    if (!hit) return null;
    kinds.add(hit);
  }
  return kinds.size === 1 ? [...kinds][0]! : null;
}

/** `*…*`, `(…)` or `[…]` — the shapes a stage direction takes in ASR text. */
const MARKER = /\*+([^*]+?)\*+|\(([^)]+?)\)|\[([^\]]+?)\]/g;

/**
 * The non-speech event this utterance IS — when the WHOLE utterance is a
 * stage direction and nothing else (a pure "*cough*", "*cough* *c ough *",
 * "(coughs)", "cough cough"). A mixed row — words plus a "*coughing*" inside
 * them — is speech and returns null: it stays a mic speech row.
 */
export function nonSpeechKind(text: string): NonSpeechKind | null {
  const raw = String(text ?? "").trim();
  if (!raw) return null;
  let first: NonSpeechKind | null = null;
  let sawMarker = false;
  const rest = raw.replace(MARKER, (_whole, a?: string, b?: string, c?: string) => {
    sawMarker = true;
    const kind = soundKind(a ?? b ?? c ?? "");
    if (!kind) {
      first = null;
      return "";
    }
    if (first === null) first = kind;
    else if (first !== kind) first = null; // two different sounds ("*cough* *sigh*") — leave it speech
    return " ";
  });
  if (sawMarker) {
    // anything but punctuation/whitespace left over means words were spoken too
    if (/[a-z0-9]/i.test(rest)) return null;
    return first;
  }
  // no markers at all: a bare run of sound words ("cough cough") is an event too
  return soundKind(raw);
}

/**
 * The classifier `RoomListener` calls on each mic entry (closed or interim):
 * a pure non-speech stage direction is stamped `event: "<kind>"`. An echo of
 * the suit's own voice is left as the echo it is.
 */
export function eventClassifier(entry: TranscriptEntry): TranscriptEntry {
  if (entry.sourceKind !== "microphone") return entry;
  if (entry.event) return entry;
  if (entry.echo === true) return entry;
  const kind = nonSpeechKind(entry.text);
  return kind ? { ...entry, event: kind } : entry;
}
