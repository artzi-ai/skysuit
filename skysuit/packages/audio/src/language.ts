/**
 * THE LANGUAGE AN UTTERANCE WAS SPOKEN IN — marked on the chat message so a
 * non-English utterance is clear (and can be rendered RTL, e.g. Hebrew).
 *
 * The ASR result's own `language` wins when an engine reports one. A
 * WhisperLiveKit REST door answers `language: "unknown"` when it auto-detects,
 * so when nothing is reported the text's own SCRIPT names the language —
 * Hebrew, Arabic, Cyrillic, Greek, CJK, Hangul, Devanagari, Thai. Latin script
 * is never named: English is the default and carries no tag.
 */

export interface ScriptLanguage {
  language: string;
  /** the Unicode blocks the script occupies: [low, high] inclusive, code points */
  ranges: Array<[number, number]>;
}

/** The non-Latin scripts this detector names, by Unicode block. */
export const SCRIPT_LANGUAGES: ScriptLanguage[] = [
  { language: "he", ranges: [[0x0590, 0x05ff], [0xfb1d, 0xfb4f]] },
  {
    language: "ar",
    ranges: [[0x0600, 0x06ff], [0x0750, 0x077f], [0x08a0, 0x08ff], [0xfb50, 0xfdff], [0xfe70, 0xfeff]],
  },
  { language: "ru", ranges: [[0x0400, 0x04ff]] },
  { language: "el", ranges: [[0x0370, 0x03ff], [0x1f00, 0x1fff]] },
  { language: "ja", ranges: [[0x3040, 0x30ff]] },
  { language: "ko", ranges: [[0xac00, 0xd7af], [0x1100, 0x11ff]] },
  { language: "zh", ranges: [[0x3400, 0x4dbf], [0x4e00, 0x9fff]] },
  { language: "hi", ranges: [[0x0900, 0x097f]] },
  { language: "th", ranges: [[0x0e00, 0x0e7f]] },
];

/** Whisper's older language codes, normalised to the current ISO 639-1. */
const ALIASES: Record<string, string> = { iw: "he", in: "id", ji: "yi", jw: "jv" };

/**
 * A language code normalised to lowercase ISO 639-1 (whisper's older `iw`→`he` etc.);
 * undefined for auto/unknown/empty — "not a language".
 */
export function normalizeLanguageCode(reported?: unknown): string | undefined {
  const raw = typeof reported === "string" ? reported.trim().toLowerCase() : "";
  if (!raw || raw === "unknown" || raw === "auto" || raw === "none") return undefined;
  return ALIASES[raw] ?? raw;
}

function scriptOf(codePoint: number): string | undefined {
  for (const script of SCRIPT_LANGUAGES) {
    for (const [lo, hi] of script.ranges) {
      if (codePoint >= lo && codePoint <= hi) return script.language;
    }
  }
  return undefined;
}

/**
 * The language the TEXT's own script names — the script most of its letters
 * are written in — or undefined when it is Latin script (or too short to
 * call: fewer than two letters of the script).
 */
export function scriptLanguage(text: string): string | undefined {
  const counts = new Map<string, number>();
  for (const ch of text) {
    const cp = ch.codePointAt(0);
    if (cp === undefined) continue;
    const language = scriptOf(cp);
    if (language) counts.set(language, (counts.get(language) ?? 0) + 1);
  }
  let best: string | undefined;
  let bestCount = 0;
  for (const [language, count] of counts) {
    if (count > bestCount) {
      best = language;
      bestCount = count;
    }
  }
  return bestCount >= 2 ? best : undefined;
}

/**
 * The language of one utterance: the ASR's own answer when it has one that is
 * a language (never "unknown"/"auto"), else the text's script.
 */
export function utteranceLanguage(text: string, reported?: string | null): string | undefined {
  const normalized = normalizeLanguageCode(reported);
  if (normalized) return normalized;
  return scriptLanguage(text);
}
