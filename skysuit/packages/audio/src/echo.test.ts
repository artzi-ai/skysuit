import test from "node:test";
import assert from "node:assert/strict";
import { mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import type { TranscriptEntry } from "@skysuit/contracts";
import {
  ECHO_MIN_LINE_COVERAGE,
  ECHO_MIN_SHARED,
  echoClassifier,
  echoTokens,
  matchEcho,
  readSpokenLines,
  speakDurationMs,
  spokenLogPath,
  type SpokenLine,
} from "./echo.js";

function mic(startedAt: string, endedAt: string, text: string): TranscriptEntry {
  return { at: endedAt, sourceId: "mic", sourceKind: "microphone", startedAt, endedAt, text };
}

test("echoTokens lowercases and keeps words only", () => {
  assert.deepEqual(echoTokens("Glad you like it — that's the new voice."), ["glad", "you", "like", "it", "that's", "the", "new", "voice"]);
  assert.deepEqual(echoTokens("   "), []);
});

test("speakDurationMs grows with the line and has a floor", () => {
  assert.equal(speakDurationMs("Yes."), 1200);
  assert.ok(speakDurationMs("a much longer spoken line that would take a while to say out loud") > 3000);
});

test("matchEcho flags a mic utterance that repeats the line the suit was speaking", () => {
  // a real pair: the agent's line, the mic's echo of it
  const spoken: SpokenLine[] = [
    {
      at: "2026-12-15T21:13:01.304Z",
      text: "It really is. You talk, I hear you, and I answer right here in the suit — about two seconds from you",
    },
  ];
  const m = mic(
    "2026-12-15T21:13:00.710Z",
    "2026-12-15T21:13:15.710Z",
    "It is a bit magic. You hear you here in the suit doing here in the suit",
  );
  const match = matchEcho(m, spoken);
  assert.ok(match);
  assert.equal(match.echo, true);
  assert.equal(match.echoOf, spoken[0]!.at);
  assert.ok(match.coverage >= 0.5);
});

test("matchEcho does not flag the wearer's words: a line that did not overlap, or unrelated words", () => {
  const spoken: SpokenLine[] = [
    { at: "2026-12-15T21:14:01.436Z", text: "Fast bridge test — hear this? Under a second now." },
  ];
  // same words but 40 s before the spoken line: no overlap
  assert.equal(matchEcho(mic("2026-12-15T21:13:00.000Z", "2026-12-15T21:13:20.000Z", "Fast bridge test hear this under a second now"), spoken), null);
  // in the window but unrelated
  assert.equal(matchEcho(mic("2026-12-15T21:14:02.000Z", "2026-12-15T21:14:05.000Z", "How do we increase parallelism?"), spoken), null);
});

test("matchEcho requires enough shared words — a short wearer phrase that echoes one word is not an echo", () => {
  const spoken: SpokenLine[] = [
    { at: "2026-12-15T21:13:23.314Z", text: "Glad you like it — that's the new voice, and it's all yours." },
  ];
  // "I'm enjoying it" shares only "enjoying"/"it" (2 < ECHO_MIN_SHARED)
  const m = matchEcho(mic("2026-12-15T21:13:23.000Z", "2026-12-15T21:13:24.000Z", "I'm enjoying it"), spoken);
  assert.equal(m, null);
  assert.equal(ECHO_MIN_SHARED, 3);
});

test("matchEcho flags a MIXED row — our echo merged with the wearer's own words", () => {
  // the suit spoke 21:38:55.371Z "Queue echo test one." and 21:38:57.419Z "Queue echo test two."
  // inside the mic window 21:38:49.610→21:39:04.610Z; ASR merged the echo with the wearer's
  // own words in one row. Mic coverage is 3/10 distinct words = 0.30 (< 0.5), but 3 of the
  // spoken line's 4 distinct words were heard back (line coverage 0.75).
  const spoken: SpokenLine[] = [
    { at: "2026-12-15T21:38:55.371Z", text: "Queue echo test one." },
    { at: "2026-12-15T21:38:57.419Z", text: "Queue echo test two." },
  ];
  const m = mic(
    "2026-12-15T21:38:49.610Z",
    "2026-12-15T21:39:04.610Z",
    "Cue echo test one. Cue echo test two . - Okay, I also won the echo",
  );
  const match = matchEcho(m, spoken);
  assert.ok(match);
  assert.equal(match.echo, true);
  assert.ok(match.coverage >= ECHO_MIN_LINE_COVERAGE);
  // the wearer's own words over the same window are still not an echo
  assert.equal(
    matchEcho(mic("2026-12-15T21:38:55.000Z", "2026-12-15T21:38:58.000Z", "Okay, I also want the echo not to appear in the live mic input"), spoken),
    null,
  );
});

test("matchEcho flags the app's SHORT startup line heard back on the mic", () => {
  // spoken.jsonl 22:21:32.715Z "System starting..." (2 distinct words, no durationMs);
  // live.json mic row startedAt 22:21:34.418Z / endedAt 22:21:35.378Z "System Starting."
  // — 2 tokens < ECHO_MIN_SHARED 3, so it slipped echo marking and woke an agent run.
  const spoken: SpokenLine[] = [{ at: "2026-12-15T22:21:32.715Z", text: "System starting..." }];
  const match = matchEcho(mic("2026-12-15T22:21:34.418Z", "2026-12-15T22:21:35.378Z", "System Starting."), spoken);
  assert.ok(match);
  assert.equal(match.echo, true);
  assert.equal(match.echoOf, spoken[0]!.at);
  // the tail the ASR heard alone (22:25:01Z "starting.") is contained in the same line
  assert.equal(matchEcho(mic("2026-12-15T22:24:58.400Z", "2026-12-15T22:24:59.000Z", "starting."), [{ at: "2026-12-15T22:24:57.963Z", text: "System starting..." }])?.echo, true);
  // a wearer saying the same words far from the playback is NOT an echo
  assert.equal(matchEcho(mic("2026-12-15T22:23:00.000Z", "2026-12-15T22:23:01.000Z", "System Starting."), spoken), null);
  // a short row whose word is not in the short line is NOT an echo
  assert.equal(matchEcho(mic("2026-12-15T22:21:34.418Z", "2026-12-15T22:21:35.378Z", "Pineapple."), spoken), null);
  // a short row over a LONG spoken line still needs the normal shared-word floor
  assert.equal(matchEcho(mic("2026-12-15T22:21:34.418Z", "2026-12-15T22:21:35.378Z", "System Starting."), [{ at: "2026-12-15T22:21:32.715Z", text: "Done — every reply in the chat now shows, to its left at the same height, the message that caused it: its id and words." }]), null);
});

test("matchEcho flags a SHORT mic row heard off the TAIL of a long spoken line", () => {
  // spoken.jsonl 23:20:05.001Z durationMs 11877 (playback ends 23:20:16.878Z); the mic row
  // 23:20:16.430→17.870Z "in shape ." — 2 distinct words < ECHO_MIN_SHARED 3, so the
  // shared-word floor rejected it and the echo routed as wearer input and woke a run.
  const spoken: SpokenLine[] = [
    {
      at: "2026-12-15T23:20:05.001Z",
      durationMs: 11877,
      text: "Right — it is the same wave every time, just taller or shorter. A change is going in now so the wave itself reshapes while I speak, instead of holding one constant shape.",
    },
  ];
  const match = matchEcho(mic("2026-12-15T23:20:16.430Z", "2026-12-15T23:20:17.870Z", "in shape ."), spoken);
  assert.ok(match);
  assert.equal(match.echo, true);
  assert.equal(match.echoOf, "2026-12-15T23:20:05.001Z");
  // a wearer's two words that happen to sit MID-LINE (not the line's tail) stay null
  assert.equal(matchEcho(mic("2026-12-15T23:20:10.000Z", "2026-12-15T23:20:11.000Z", "going in"), spoken), null);
  // a wearer's two words both in the line but with an outside word are not containment
  assert.equal(matchEcho(mic("2026-12-15T23:20:16.430Z", "2026-12-15T23:20:17.870Z", "shape now"), spoken), null);
  // one word on the tail of a long line is not enough (a bare "shape" can be the wearer)
  assert.equal(matchEcho(mic("2026-12-15T23:20:16.430Z", "2026-12-15T23:20:17.870Z", "shape"), spoken), null);
});

test("matchEcho only looks at microphone entries (never another audio source)", () => {
  const spoken: SpokenLine[] = [{ at: "2026-12-15T21:14:01.436Z", text: "Fast bridge test — hear this? Under a second now." }];
  const system: TranscriptEntry = {
    at: "2026-12-15T21:14:02.000Z",
    sourceId: "system",
    sourceKind: "system",
    startedAt: "2026-12-15T21:14:02.000Z",
    endedAt: "2026-12-15T21:14:02.000Z",
    text: "Fast bridge test — hear this? Under a second now.",
  };
  assert.equal(matchEcho(system, spoken), null);
});

test("matchEcho does NOT flag the wearer's reply to our line once the line has ENDED", () => {
  // the suit spoke "Morning Ava — how are you doing today?" 06:37:21.574Z (1856 ms →
  // ended 06:37:23.430Z); Ava answered "I'm doing well, how are you doing? How did you
  // sleep?" 06:37:24.557→06:37:27.587Z. The old 1500 ms pre-tolerance accepted a mic row
  // that started 1127 ms AFTER the spoken line ended, so the reply was stamped echo and
  // never routed. Every one of the 161 true echoes in the 4-day transcript starts while
  // the line is still playing (>= 1223 ms before its end).
  const spoken: SpokenLine[] = [
    { at: "2026-12-18T06:37:21.574Z", text: "Morning Ava — how are you doing today?", durationMs: 1856 },
  ];
  // the wearer's reply, 1127 ms after the line ended: NOT an echo
  assert.equal(matchEcho(mic("2026-12-18T06:37:24.557Z", "2026-12-18T06:37:27.587Z", "I'm doing well, how are you doing? How did you sleep?"), spoken), null);
  // the same words heard WHILE the line is playing are still an echo (control)
  const during = matchEcho(mic("2026-12-18T06:37:22.000Z", "2026-12-18T06:37:23.000Z", "Morning Ava, how are you doing today?" ), spoken);
  assert.equal(during?.echo, true);
  assert.equal(during?.echoOf, spoken[0]!.at);
  // a 12-16 specimen: "The keyword is bottle cap." 12:35:39.037Z (1568 ms → ended :40.605Z);
  // Ava's "Yeah, I know what the keyword is. How is it related here?" started :41.826Z
  // (1221 ms after the line ended) and was stamped echo — NOT an echo now
  const cap: SpokenLine[] = [{ at: "2026-12-16T12:35:39.037Z", text: "The keyword is bottle cap.", durationMs: 1568 }];
  assert.equal(matchEcho(mic("2026-12-16T12:35:41.826Z", "2026-12-16T12:35:44.676Z", "Yeah, I know what the keyword is. How is it related here?"), cap), null);
});

test("matchEcho does NOT flag a line that only STARTS after the mic row CLOSED", () => {
  // mic row 10:54:24.809→10:54:28.829Z "Oh, I see a narrow screen pointing on one of the
  // runs." (speaker Ava, voiceprint match); the suit's ANSWER to it starts 10:54:30.804Z —
  // 1975 ms AFTER the mic closed, inside the old 2000 ms post-tolerance (start > micEnd +
  // 2000), so it re-derived to an echo — but a line nobody had spoken yet cannot have
  // been heard inside the window. All 161 true echoes start BEFORE the mic closed
  // (largest gap −769 ms).
  const line = "Yes, Ava — arrows are available now: I can draw an arrow on your screen, and one is pointing at SUJ7's row in the WORKING list.";
  assert.equal(
    matchEcho(
      mic("2026-12-16T10:54:24.809Z", "2026-12-16T10:54:28.829Z", "Oh, I see a narrow screen pointing on one of the runs."),
      [{ at: "2026-12-16T10:54:30.804Z", text: line }],
    ),
    null,
  );
  // control: the same line playing BEFORE the mic closed is still an echo
  const during = matchEcho(
    mic("2026-12-16T10:54:24.809Z", "2026-12-16T10:54:28.829Z", "Oh, I see a narrow screen pointing on one of the runs."),
    [{ at: "2026-12-16T10:54:27.500Z", text: line }],
  );
  assert.equal(during?.echo, true);
});

test("the spoken line's exact durationMs (the karaoke timings) bounds the echo window", () => {
  // the same words: with the text estimate (4 s) a mic utterance starting at 02.5 s would
  // still overlap; the /align durationMs of 2 s says the line finished before it
  const words = "Fast bridge test hear this under a second now";
  const micEntry = mic("2026-12-15T21:00:02.500Z", "2026-12-15T21:00:04.500Z", words);
  assert.equal(matchEcho(micEntry, [{ at: "2026-12-15T21:00:00.000Z", text: words }])?.echo, true);
  assert.equal(matchEcho(micEntry, [{ at: "2026-12-15T21:00:00.000Z", text: words, durationMs: 2000 }]), null);
});

test("readSpokenLines reads the spoken log, skipping junk lines and a missing file", () => {
  const dir = mkdtempSync(join(tmpdir(), "echo-"));
  try {
    assert.deepEqual(readSpokenLines(dir), []);
    writeFileSync(
      spokenLogPath(dir),
      ['{"at":"2026-12-15T21:14:01.436Z","text":"Fast bridge test — hear this? Under a second now.","voice":"en_US-ryan-high","durationMs":2840}', "not json", '{"nope":1}'].join("\n") + "\n",
      "utf8",
    );
    const lines = readSpokenLines(dir);
    assert.equal(lines.length, 1);
    assert.equal(lines[0]!.at, "2026-12-15T21:14:01.436Z");
    assert.equal(lines[0]!.voice, "en_US-ryan-high");
    assert.equal(lines[0]!.durationMs, 2840);
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});

test("echoClassifier stamps echo + echoOf on a matching mic entry, and passes others through untouched", () => {
  const dir = mkdtempSync(join(tmpdir(), "echo-"));
  try {
    writeFileSync(
      spokenLogPath(dir),
      JSON.stringify({
        at: "2026-12-15T21:14:01.436Z",
        text: "Fast bridge test — hear this? Under a second now.",
      }) + "\n",
      "utf8",
    );
    const classify = echoClassifier(dir);
    const echo = classify(mic("2026-12-15T21:14:01.800Z", "2026-12-15T21:14:05.600Z", "Fast bridge test, hear this? Under a second now."));
    assert.equal(echo.echo, true);
    assert.equal(echo.echoOf, "2026-12-15T21:14:01.436Z");
    const wearer = classify(mic("2026-12-15T21:15:00.000Z", "2026-12-15T21:15:04.000Z", "Now let's talk about the schedule for tomorrow."));
    assert.equal(wearer.echo, undefined);
    assert.equal(wearer.echoOf, undefined);
    // an interim live caption is classified too — the mic hears our own voice
    // while it plays, so the live row must not read as the wearer's either
    const interim = classify({ ...mic("2026-12-15T21:14:02.000Z", "2026-12-15T21:14:02.000Z", "Fast bridge test hear this"), interim: true });
    assert.equal(interim.echo, true);
    assert.equal(interim.echoOf, "2026-12-15T21:14:01.436Z");
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});
