import type { TranscriptEntry } from "@skysuit/contracts";

/**
 * ADDRESSING — which utterance the agent will act on (the `mark` the live
 * transcript highlights). The seam is one function: an `Addresser` reads a
 * TranscriptEntry and says `{ act, by, reason }`, or says nothing (no mark).
 *
 * `nameAddresser` is the v1 rule: the agent will act on an utterance when it
 * hears its own name (config.identity.name) — "Skysuit, draw a box around
 * the button". A smarter addresser (the agent itself, or a model) is another
 * function plugged into the same seam, and a mark the agent sets later rides
 * `LiveTranscript.mark(key, …)`.
 */

export interface AddressDecision {
  act: boolean;
  by: string;
  reason?: string;
}

export type Addresser = (entry: TranscriptEntry) => AddressDecision | undefined;

function escapeRegex(text: string): string {
  return text.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
}

/** Lowercase, letters+digits only — so an ASR split ("Sky suit") still finds "Skysuit". */
function squish(text: string): string {
  return text.toLowerCase().replace(/[^a-z0-9]+/g, "");
}

export interface NameAddresserOptions {
  /** the names the agent answers to — config.identity.name at least */
  names: string[];
  /** value written to mark.by (default "name") */
  by?: string;
}

export function nameAddresser(options: NameAddresserOptions): Addresser {
  const names = options.names.map((name) => name.trim()).filter(Boolean);
  if (!names.length) throw new Error("nameAddresser: at least one name is required");
  const by = options.by ?? "name";
  const word = new RegExp(`\\b(${names.map(escapeRegex).join("|")})\\b`, "i");
  const squished = names.map((name) => ({ name, key: squish(name) })).filter((x) => x.key.length > 0);
  return (entry) => {
    const match = word.exec(entry.text);
    if (match) return { act: true, by, reason: `heard "${match[1]}"` };
    // Whisper writes a compound name as two words ("Skysuit" → "Sky suit"):
    // compare with whitespace/punctuation removed so the agent's own name is
    // never lost to the ASR's spelling.
    const flat = squish(entry.text);
    const split = squished.find((x) => flat.includes(x.key));
    if (split) return { act: true, by, reason: `heard "${split.name}" (ASR-split)` };
    return undefined;
  };
}
