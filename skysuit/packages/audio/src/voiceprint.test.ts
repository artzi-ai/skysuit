import test from "node:test";
import assert from "node:assert/strict";
import { mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import {
  buildProfile,
  extractVoiceSample,
  leaveOneOutScores,
  readVoiceprintProfile,
  scoreVoiceSample,
  updateProfile,
  VOICEPRINT_DEFAULT_THRESHOLD,
  VOICEPRINT_DIMS,
  VOICEPRINT_UBM,
  VoiceprintIdentifier,
  readVoiceprintProfiles,
  voiceprintDir,
  voiceprintProfilePath,
  voiceprintSpeakerPath,
  writeVoiceprintProfile,
  type VoiceSample,
  type VoiceprintProfile,
} from "./voiceprint.js";

/**
 * A deterministic synthetic vowel: a harmonic series at f0 whose amplitudes
 * follow two formant resonances. Two calls with the same speaker parameters
 * (different phase offset) stand for two utterances of one voice; a changed
 * f0 / formants stands for a different voice.
 */
function synthVoice(opts: { seconds?: number; f0: number; formants: [number, number]; phase?: number; seed?: number }): Int16Array {
  const sr = 16_000;
  const seconds = opts.seconds ?? 2;
  const n = Math.round(sr * seconds);
  const out = new Int16Array(n);
  const phase = opts.phase ?? 0;
  let seed = opts.seed ?? 7;
  const rand = () => {
    seed = (seed * 1103515245 + 12345) & 0x7fffffff;
    return seed / 0x7fffffff - 0.5;
  };
  for (let i = 0; i < n; i++) {
    const t = i / sr;
    let s = 0;
    for (let h = 1; h <= 30; h++) {
      const f = h * opts.f0;
      if (f > 7400) break;
      const g1 = Math.exp(-(((f - opts.formants[0]) / 180) ** 2));
      const g2 = 0.6 * Math.exp(-(((f - opts.formants[1]) / 320) ** 2));
      // a slight glide so the signal is not a pure stationary tone
      const glide = 1 + 0.01 * Math.sin(2 * Math.PI * 0.7 * t);
      s += ((g1 + g2 + 0.05) / h) * Math.cos(2 * Math.PI * f * t * glide + phase * h);
    }
    // amplitude envelope (syllables) + a little noise
    const env = 0.55 + 0.45 * Math.sin(2 * Math.PI * 1.3 * t) ** 2;
    s = env * s * 0.25 + rand() * 0.005;
    out[i] = Math.max(-32000, Math.min(32000, Math.round(s * 32000)));
  }
  return out;
}

function sampleOf(opts: Parameters<typeof synthVoice>[0]): VoiceSample {
  const s = extractVoiceSample(synthVoice(opts));
  assert.ok(s, "synthetic voice yields a sample");
  return s!;
}

test("extractVoiceSample returns 19-dim MFCC frames and reads the pitch", () => {
  const s = sampleOf({ f0: 100, formants: [700, 1200] });
  assert.ok(s.frames.length > 20);
  assert.equal(s.frames[0]!.length, VOICEPRINT_DIMS);
  assert.equal(s.frames[0]!.length, 19);
  assert.ok(s.frames.every((f) => f.every((x) => Number.isFinite(x))), "finite frames");
  assert.ok(s.f0Hz !== undefined && Math.abs(s.f0Hz - 100) < 4, `f0 ${s.f0Hz}`);
});

test("the LLR separates one voice from a different voice", () => {
  const mine = [sampleOf({ f0: 100, formants: [700, 1200], phase: 0.1, seed: 1 }), sampleOf({ f0: 100, formants: [710, 1210], phase: 0.7, seed: 2 }), sampleOf({ f0: 99, formants: [690, 1190], phase: 1.4, seed: 3 })];
  const profile = buildProfile(mine, { name: "Ava" });
  const same = sampleOf({ f0: 101, formants: [700, 1200], phase: 0.9, seed: 11 });
  const other = sampleOf({ f0: 220, formants: [350, 2300], phase: 0.3, seed: 12 });
  const sSame = scoreVoiceSample(same, profile.model);
  const sOther = scoreVoiceSample(other, profile.model);
  assert.ok(sSame > profile.threshold, `same-voice LLR ${sSame} > threshold ${profile.threshold}`);
  assert.ok(sOther < profile.threshold, `other-voice LLR ${sOther} < threshold ${profile.threshold}`);
  assert.ok(sSame - sOther > 1, `margin ${sSame - sOther}`);
});

test("buildProfile: model, count, frames, threshold, and JSON roundtrip", () => {
  const samples = [
    sampleOf({ f0: 100, formants: [700, 1200], phase: 0.1, seed: 1 }),
    sampleOf({ f0: 101, formants: [710, 1210], phase: 0.7, seed: 2 }),
    sampleOf({ f0: 99, formants: [690, 1190], phase: 1.4, seed: 3 }),
  ];
  const profile = buildProfile(samples, { name: "Ava", now: () => new Date("2026-12-15T23:00:00.000Z") });
  assert.equal(profile.version, 2);
  assert.equal(profile.name, "Ava");
  assert.equal(profile.dimensions, VOICEPRINT_DIMS);
  assert.equal(profile.model.mean.length, VOICEPRINT_DIMS);
  assert.equal(profile.model.variance.length, VOICEPRINT_DIMS);
  assert.equal(profile.model.mean.length, VOICEPRINT_UBM.mean.length);
  assert.equal(profile.count, 3);
  assert.equal(profile.frames, samples.reduce((n, s) => n + s.frames.length, 0));
  assert.equal(profile.threshold, VOICEPRINT_DEFAULT_THRESHOLD);
  assert.ok(profile.f0Hz !== undefined && profile.f0Hz > 90 && profile.f0Hz < 110);
  assert.ok(profile.model.variance.every((v) => v > 0));

  const diag = leaveOneOutScores(samples);
  assert.equal(diag.scores.length, 3);
  assert.ok(diag.min > profile.threshold, `loo min ${diag.min}`);

  const dir = mkdtempSync(join(tmpdir(), "voiceprint-"));
  try {
    const path = voiceprintProfilePath(join(dir, "data"));
    writeVoiceprintProfile(path, profile);
    const back = readVoiceprintProfile(path);
    assert.ok(back);
    assert.deepEqual(back!.model, profile.model);
    assert.equal(back!.threshold, profile.threshold);
    assert.equal(back!.name, "Ava");
    assert.equal(back!.version, 2);
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});

test("updateProfile folds a matched sample into the Gaussian model and counts it", () => {
  const base = sampleOf({ f0: 100, formants: [700, 1200], phase: 0.1, seed: 5 });
  const profile = buildProfile([base, base, base], { name: "Ava" });
  const drifted = sampleOf({ f0: 92, formants: [680, 1150], phase: 0.5, seed: 6 });
  const before = scoreVoiceSample(drifted, profile.model);
  const next = updateProfile(profile, drifted, 0.25);
  const after = scoreVoiceSample(drifted, next.model);
  assert.equal(next.count, profile.count + 1);
  assert.equal(next.frames, profile.frames + drifted.frames.length);
  assert.ok(after > before, `the model moved toward the sample: ${before} → ${after}`);
});

test("repeated matched folds never widen the model into accepting another voice", () => {
  // 2026-12-24: the old updateProfile added alpha*(1-alpha)*(newMean-oldMean)^2 on
  // every fold, a random walk over the between-utterance spread. Two alternating
  // voices (the wearer + a video through the speakers) widened the variance until
  // every voice cleared the threshold: the same video clips scored 0.01 → 0.24 in
  // three minutes of live learning. The variance is now within-utterance only.
  const mine = [
    sampleOf({ f0: 100, formants: [700, 1200], phase: 0.1, seed: 31 }),
    sampleOf({ f0: 102, formants: [710, 1220], phase: 0.9, seed: 32 }),
    sampleOf({ f0: 99, formants: [695, 1190], phase: 0.4, seed: 33 }),
  ];
  const profile = buildProfile(mine, { name: "Ava" });
  const theirs = sampleOf({ f0: 220, formants: [350, 2300], phase: 0.3, seed: 34 });
  const before = scoreVoiceSample(theirs, profile.model);
  assert.ok(before < profile.threshold, `the other voice starts below the threshold: ${before}`);
  let p = profile;
  let foreignAfter: number[] = [];
  for (let i = 0; i < 200; i++) {
    // the wearer's own utterances, each a slightly different draw
    p = updateProfile(
      p, sampleOf({ f0: 98 + (i % 5), formants: [695 + (i % 7), 1190 + (i % 11)], phase: (i % 10) / 10, seed: 40 + i }), 0.05);
    if (i % 50 === 49) foreignAfter.push(scoreVoiceSample(theirs, p.model));
  }
  assert.ok(
    foreignAfter.every((s) => s < profile.threshold),
    `200 folds kept the other voice out: ${before} → ${foreignAfter.map((s) => s.toFixed(3)).join(", ")}`);
  for (let d = 0; d < p.model.variance.length; d++) {
    assert.ok(p.model.variance[d]! <= VOICEPRINT_UBM.variance[d]! + 1e-9, `dim ${d} stays within generic speech`);
  }
});

test("VoiceprintIdentifier: names a match, marks a non-match not Ava, never learns from a non-match", () => {
  const mine = synthVoice({ f0: 100, formants: [700, 1200], phase: 0.1, seed: 10 });
  const mine2 = synthVoice({ f0: 102, formants: [710, 1220], phase: 0.9, seed: 11 });
  const theirs = synthVoice({ f0: 220, formants: [350, 2300], phase: 0.3, seed: 12 });
  const s1 = extractVoiceSample(mine)!;
  const s2 = extractVoiceSample(mine2)!;
  const s3 = extractVoiceSample(synthVoice({ f0: 99, formants: [695, 1190], phase: 0.4, seed: 13 }))!;
  const profile = buildProfile([s1, s2, s3], { name: "Ava" });
  const id = new VoiceprintIdentifier(profile);

  const ok = id.identify(mine, 16_000);
  assert.ok(ok && ok.match === true, `expected match, got ${JSON.stringify(ok)}`);
  assert.equal(ok!.speaker, "Ava");
  assert.ok(ok!.score >= profile.threshold);

  const other = id.identify(theirs, 16_000);
  assert.ok(other && other.match === false, `expected non-match, got ${JSON.stringify(other)}`);
  assert.equal(other!.speaker, "not Ava");

  const countBefore = id.current.count;
  const modelBefore = JSON.stringify(id.current.model);
  id.learn(theirs, 16_000);
  assert.equal(id.current.count, countBefore, "a non-match is not learned");
  assert.equal(JSON.stringify(id.current.model), modelBefore);

  id.learn(mine, 16_000);
  assert.equal(id.current.count, countBefore + 1, "a match is learned");
});

test("VoiceprintIdentifier: writes the adapted profile back when a profilePath is given", () => {
  const dir = mkdtempSync(join(tmpdir(), "voiceprint-learn-"));
  try {
    const path = voiceprintProfilePath(join(dir, "data"));
    const mine = synthVoice({ f0: 100, formants: [700, 1200], phase: 0.1, seed: 20 });
    const s = extractVoiceSample(mine)!;
    const profile: VoiceprintProfile = buildProfile([s, s, s], { name: "Ava" });
    writeVoiceprintProfile(path, profile);
    const id = new VoiceprintIdentifier(profile, { profilePath: path, alpha: 0.05 });
    id.learn(mine, 16_000);
    const onDisk = readVoiceprintProfile(path);
    assert.ok(onDisk);
    assert.equal(onDisk!.count, profile.count + 1);
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});

test("extractVoiceSample: silence yields null and non-16k input is resampled", () => {
  assert.equal(extractVoiceSample(new Int16Array(16_000), 16_000), null);
  const pcm16 = synthVoice({ f0: 100, formants: [700, 1200] });
  const pcm32 = new Int16Array(pcm16.length * 2);
  for (let i = 0; i < pcm16.length; i++) {
    pcm32[i * 2] = pcm16[i]!;
    pcm32[i * 2 + 1] = pcm16[i]!;
  }
  const a = extractVoiceSample(pcm16, 16_000);
  const b = extractVoiceSample(pcm32, 32_000);
  assert.ok(a && b);
  assert.equal(a!.frames.length, b!.frames.length);
  const profile = buildProfile([a!], { name: "Ava" });
  assert.ok(Math.abs(scoreVoiceSample(a!, profile.model) - scoreVoiceSample(b!, profile.model)) < 1e-6);
});

test("multiple enrolled speakers: a second profile (Tal) is named, the wearer stays Ava, a stranger is unknown", () => {
  const avaA = extractVoiceSample(synthVoice({ f0: 100, formants: [700, 1200], phase: 0.1, seed: 30 }))!;
  const avaB = extractVoiceSample(synthVoice({ f0: 101, formants: [710, 1210], phase: 0.6, seed: 31 }))!;
  const talA = extractVoiceSample(synthVoice({ f0: 215, formants: [400, 2100], phase: 0.2, seed: 32 }))!;
  const talB = extractVoiceSample(synthVoice({ f0: 218, formants: [410, 2150], phase: 0.8, seed: 33 }))!;
  const ava = buildProfile([avaA, avaB], { name: "Ava" });
  const tal = buildProfile([talA, talB], { name: "Tal" });
  const id = new VoiceprintIdentifier([ava, tal]);

  const e = id.identify(synthVoice({ f0: 99, formants: [695, 1195], phase: 0.4, seed: 35 }), 16_000);
  assert.equal(e?.speaker, "Ava");
  assert.equal(e?.match, true);

  const t = id.identify(synthVoice({ f0: 216, formants: [405, 2120], phase: 0.9, seed: 36 }), 16_000);
  assert.equal(t?.speaker, "Tal");
  assert.equal(t?.match, true);

  const s = id.identify(synthVoice({ f0: 160, formants: [500, 1600], phase: 0.5, seed: 34 }), 16_000);
  assert.equal(s?.match, false);
  assert.equal(s?.speaker, "unknown", "a stranger matches no enrolled speaker");
});

test("readVoiceprintProfiles: profile.json (wearer) first, then <name>.json; an enroll is picked up without a new identifier", () => {
  const dir = mkdtempSync(join(tmpdir(), "voiceprint-multi-"));
  try {
    const dataDir = join(dir, "data");
    const avaA = extractVoiceSample(synthVoice({ f0: 100, formants: [700, 1200], phase: 0.1, seed: 40 }))!;
    const avaB = extractVoiceSample(synthVoice({ f0: 101, formants: [710, 1210], phase: 0.6, seed: 41 }))!;
    const talA = extractVoiceSample(synthVoice({ f0: 215, formants: [400, 2100], phase: 0.2, seed: 42 }))!;
    const talB = extractVoiceSample(synthVoice({ f0: 218, formants: [410, 2150], phase: 0.8, seed: 43 }))!;
    const ava = buildProfile([avaA, avaB], { name: "Ava" });
    const tal = buildProfile([talA, talB], { name: "Tal" });
    writeVoiceprintProfile(voiceprintProfilePath(dataDir), ava);
    const talPath = voiceprintSpeakerPath(dataDir, "Tal");
    assert.ok(talPath.endsWith("tal.json"));

    const id = new VoiceprintIdentifier([ava], { profilesDir: voiceprintDir(dataDir) });
    assert.deepEqual(id.profiles.map((p) => p.name), ["Ava"]);
    assert.equal(id.identify(synthVoice({ f0: 216, formants: [405, 2120], phase: 0.9, seed: 44 }), 16_000)?.match, false);

    // warm up the dir mtime, then enroll Tal while the identifier is alive
    const wait = (ms: number) => Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, ms);
    wait(20);
    writeVoiceprintProfile(talPath, tal);

    const t = id.identify(synthVoice({ f0: 216, formants: [405, 2120], phase: 0.3, seed: 45 }), 16_000);
    assert.equal(t?.speaker, "Tal", "a new profile file is picked up on the next identify");
    assert.equal(t?.match, true);

    const loaded = readVoiceprintProfiles(dataDir);
    assert.deepEqual(loaded.map((e) => e.profile.name), ["Ava", "Tal"], "wearer first");

    // learn folds into TAL's file (the matched profile), not the wearer's
    id.learn(synthVoice({ f0: 216, formants: [405, 2120], phase: 0.7, seed: 46 }), 16_000);
    assert.equal(readVoiceprintProfile(talPath)!.count, tal.count + 1);
    assert.equal(readVoiceprintProfile(voiceprintProfilePath(dataDir))!.count, ava.count);
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});
