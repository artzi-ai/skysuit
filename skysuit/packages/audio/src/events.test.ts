import test from "node:test";
import assert from "node:assert/strict";
import type { TranscriptEntry } from "@skysuit/contracts";
import { eventClassifier, nonSpeechKind, soundKind } from "./events.js";

function mic(text: string): TranscriptEntry {
  return {
    at: "2026-12-15T22:09:16.579Z",
    sourceId: "mic",
    sourceKind: "microphone",
    startedAt: "2026-12-15T22:08:58.282Z",
    endedAt: "2026-12-15T22:09:13.282Z",
    text,
  };
}

test("soundKind names one sound word and drops ASR splits inside it", () => {
  assert.equal(soundKind("cough"), "cough");
  assert.equal(soundKind("Coughs"), "cough");
  assert.equal(soundKind("c ough"), "cough"); // whisper's split of one cough
  assert.equal(soundKind("cough cough"), "cough");
  assert.equal(soundKind("sighing"), "sigh");
  assert.equal(soundKind("laughs"), "laugh");
  assert.equal(soundKind("hello"), null);
  assert.equal(soundKind("coughing fit"), null); // words, not just a sound
});

test("nonSpeechKind reads a pure stage direction, either marker shape", () => {
  // a measured row: the wearer's own cough
  assert.equal(nonSpeechKind("*cough* *c ough *"), "cough");
  assert.equal(nonSpeechKind("*coughing*"), "cough");
  assert.equal(nonSpeechKind("(coughs)"), "cough");
  assert.equal(nonSpeechKind("[laughs]"), "laugh");
  assert.equal(nonSpeechKind("cough cough"), "cough");
});

test("nonSpeechKind rejects a row with spoken words in it", () => {
  // a mixed row stays a speech row — the words were said, the marker rides along
  assert.equal(nonSpeechKind("Oh can't you hear me? am ... An- *coughing* ...calling you ."), null);
  assert.equal(nonSpeechKind("I said that was me coughing ."), null);
  assert.equal(nonSpeechKind("It actually says \"Cuff Cuff\" Ha ha, nice ."), null);
  // two different sounds in one row are left as speech (not one event)
  assert.equal(nonSpeechKind("*cough* *sigh*"), null);
  assert.equal(nonSpeechKind(""), null);
});

test("eventClassifier stamps `event` on a pure non-speech mic row only", () => {
  const cough = eventClassifier(mic("*cough* *c ough *"));
  assert.equal(cough.event, "cough");
  assert.equal(cough.text, "*cough* *c ough *"); // the raw ASR text is kept

  // speech is untouched
  assert.equal(eventClassifier(mic("Skysuit, draw a box around the button")).event, undefined);

  // a non-mic source is never an event
  const system: TranscriptEntry = { ...mic("*cough*"), sourceKind: "system", sourceId: "sys" };
  assert.equal(eventClassifier(system).event, undefined);

  // an echo stays an echo (its own marking, not an event)
  const echo: TranscriptEntry = { ...mic("*cough*"), echo: true, echoOf: "2026-12-15T22:09:00.000Z" };
  assert.equal(eventClassifier(echo).event, undefined);

  // an interim caption of a cough is classified too, so the live row reads as an event
  const interim: TranscriptEntry = { ...mic("*cough*"), interim: true };
  assert.equal(eventClassifier(interim).event, "cough");
});
