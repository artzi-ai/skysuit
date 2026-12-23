import { existsSync, mkdirSync, readdirSync, readFileSync, renameSync, statSync, writeFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { resamplePcm16 } from "./wav.js";

/**
 * THE VOICEPRINT — who is speaking. The suit identifies the wearer's own
 * voice so it knows when the wearer is the one speaking; it keeps updating
 * the model of the wearer's voice from new samples; and every other voice is
 * marked on screen as not the wearer, so it is not instantly acted upon (for
 * example, a video playing in the room).
 *
 * A classical speaker-verification voiceprint over the 16 kHz microphone
 * audio the room listener already holds — no model download, no service:
 *
 *   utterance PCM → 25 ms frames / 10 ms hop → pre-emphasis → Hamming → FFT
 *                 → 26-band mel filterbank → log → 20-point DCT (c1…c19)
 *                 → the voiced frames' 19-dim MFCC vectors
 *   the utterance is scored by the LOG-LIKELIHOOD RATIO of those frames under
 *   two diagonal Gaussians:
 *     - the wearer's model (mean/variance over the enrollment frames)
 *     - a universal background model (VOICEPRINT_UBM, generic speech)
 *   score = mean over frames & dims of [ NLL_ubm − NLL_wearer ]; higher = the
 *   wearer's voice. `score >= threshold` → the wearer (`speaker: "<name>"`),
 *   otherwise `speaker: "not <name>"`.
 *
 * Measured: against 100 of the wearer's own recorded voice notes (5-fold
 * held out) and 39 other voices (macOS `say` + pitch-shifted wearer), the
 * LLR separates them (AUC 0.99; p5 0.176, median 0.404; worst other voice
 * 0.068). The LIVE microphone channel reads lower than the recorded voice
 * notes (four real live utterances scored 0.090 / 0.233 / 0.117 / 0.169) so the default
 * threshold is 0.07: accepts 4/4 live wearer lines and rejects 39/39 other
 * voices; the matched frames are folded back into the model so the print
 * keeps moving toward the live channel.
 * A MATCHED utterance is folded back into the wearer's Gaussian model with a
 * small weight (alpha 0.05) so the print keeps up with a changed voice (e.g.
 * the wearer has a cold). A non-match is never learned.
 */

export const VOICEPRINT_SAMPLE_RATE = 16_000;
const FRAME = 400; // 25 ms at 16 kHz
const HOP = 160; // 10 ms
const NFFT = 512;
const N_MELS = 26;
const N_MFCC_OUT = 20; // c0 … c19 — c0 (energy) is dropped
const N_CEPS = N_MFCC_OUT - 1; // c1 … c19
export const VOICEPRINT_DIMS = N_CEPS;

/** The profile file inside the data dir: `<data>/voiceprint/profile.json`. */
export const VOICEPRINT_PROFILE_FILE = "profile.json";

export function voiceprintDir(dataDir: string): string {
  return join(dataDir, "voiceprint");
}

export function voiceprintProfilePath(dataDir: string): string {
  return join(voiceprintDir(dataDir), VOICEPRINT_PROFILE_FILE);
}

/**
 * EVERY ENROLLED SPEAKER (so another person in the room can be labelled by
 * name instead of just "not <wearer>"): the voiceprint is no longer one wearer
 * model — the directory `<data>/voiceprint/` holds the wearer's `profile.json`
 * plus one `<name>.json` per additional enrolled speaker, each with its own
 * Gaussian + threshold. `identify` grades an utterance against every profile
 * and names the best match; a voice matching none is `unknown` (and still
 * never routed).
 */
export function voiceprintNameSlug(name: string): string {
  const slug = name.trim().toLowerCase().replace(/[^a-z0-9]+/g, "-").replace(/^-+|-+$/g, "");
  return slug || "speaker";
}

/** The file an additional enrolled speaker's profile lives in: `<data>/voiceprint/<slug>.json`. */
export function voiceprintSpeakerPath(dataDir: string, name: string): string {
  return join(voiceprintDir(dataDir), `${voiceprintNameSlug(name)}.json`);
}

/** One loaded speaker profile and the file it came from. */
export interface LoadedVoiceprintProfile {
  path: string;
  profile: VoiceprintProfile;
}

/** Every speaker profile in one voiceprint directory: `profile.json` (the wearer) first, then `<name>.json` sorted. */
export function readVoiceprintProfilesFromDir(dir: string): LoadedVoiceprintProfile[] {
  let files: string[];
  try {
    files = readdirSync(dir).filter((f) => f.endsWith(".json"));
  } catch {
    return [];
  }
  files.sort((a, b) => {
    const ao = a === VOICEPRINT_PROFILE_FILE ? 0 : 1;
    const bo = b === VOICEPRINT_PROFILE_FILE ? 0 : 1;
    return ao - bo || a.localeCompare(b);
  });
  const out: LoadedVoiceprintProfile[] = [];
  const seen = new Set<string>();
  for (const f of files) {
    const path = join(dir, f);
    const profile = readVoiceprintProfile(path);
    if (!profile) continue;
    const key = profile.name.trim().toLowerCase();
    if (seen.has(key)) continue; // one profile per name — profile.json (the wearer) wins
    seen.add(key);
    out.push({ path, profile });
  }
  return out;
}

/** Every enrolled speaker profile in `<data>/voiceprint` (the wearer first). */
export function readVoiceprintProfiles(dataDir: string): LoadedVoiceprintProfile[] {
  return readVoiceprintProfilesFromDir(voiceprintDir(dataDir));
}

/* ------------------------------- FFT ---------------------------------- */

/** In-place radix-2 FFT (length must be a power of two). */
function fft(re: Float64Array, im: Float64Array): void {
  const n = re.length;
  let j = 0;
  for (let i = 1; i < n; i++) {
    let bit = n >> 1;
    while (j & bit) {
      j ^= bit;
      bit >>= 1;
    }
    j ^= bit;
    if (i < j) {
      const tr = re[i]!;
      re[i] = re[j]!;
      re[j] = tr;
      const ti = im[i]!;
      im[i] = im[j]!;
      im[j] = ti;
    }
  }
  for (let len = 2; len <= n; len <<= 1) {
    const ang = (-2 * Math.PI) / len;
    const wRe = Math.cos(ang);
    const wIm = Math.sin(ang);
    for (let i = 0; i < n; i += len) {
      let curRe = 1;
      let curIm = 0;
      for (let k = 0; k < len / 2; k++) {
        const aRe = re[i + k]!;
        const aIm = im[i + k]!;
        const bRe = re[i + k + len / 2]! * curRe - im[i + k + len / 2]! * curIm;
        const bIm = re[i + k + len / 2]! * curIm + im[i + k + len / 2]! * curRe;
        re[i + k] = aRe + bRe;
        im[i + k] = aIm + bIm;
        re[i + k + len / 2] = aRe - bRe;
        im[i + k + len / 2] = aIm - bIm;
        const nextRe = curRe * wRe - curIm * wIm;
        curIm = curRe * wIm + curIm * wRe;
        curRe = nextRe;
      }
    }
  }
}

/* --------------------------- mel + DCT -------------------------------- */

function melFilterbank(): Float64Array[] {
  const hz2mel = (f: number) => 2595 * Math.log10(1 + f / 700);
  const mel2hz = (m: number) => 700 * (10 ** (m / 2595) - 1);
  const low = hz2mel(80);
  const high = hz2mel(7600);
  const hz: number[] = [];
  for (let i = 0; i < N_MELS + 2; i++) hz.push(mel2hz(low + ((high - low) * i) / (N_MELS + 1)));
  const bins = hz.map((f) => Math.floor(((NFFT + 1) * f) / VOICEPRINT_SAMPLE_RATE));
  const nBins = NFFT / 2 + 1;
  const fb: Float64Array[] = [];
  for (let m = 1; m <= N_MELS; m++) {
    let l = bins[m - 1]!;
    let c = bins[m]!;
    let r = bins[m + 1]!;
    if (c <= l) c = l + 1;
    if (r <= c) r = c + 1;
    const row = new Float64Array(nBins);
    for (let k = l; k < Math.min(c, nBins); k++) row[k] = (k - l) / (c - l);
    for (let k = c; k < Math.min(r, nBins); k++) row[k] = (r - k) / (r - c);
    fb.push(row);
  }
  return fb;
}

function dctMatrix(): Float64Array[] {
  const rows: Float64Array[] = [];
  for (let k = 0; k < N_MFCC_OUT; k++) {
    const row = new Float64Array(N_MELS);
    for (let n = 0; n < N_MELS; n++) row[n] = Math.cos((Math.PI * k * (n + 0.5)) / N_MELS);
    rows.push(row);
  }
  return rows;
}

const MEL_FB = melFilterbank();
const DCT = dctMatrix();
const HAMMING = (() => {
  const w = new Float64Array(FRAME);
  for (let i = 0; i < FRAME; i++) w[i] = 0.54 - 0.46 * Math.cos((2 * Math.PI * i) / (FRAME - 1));
  return w;
})();

/**
 * THE UNIVERSAL BACKGROUND MODEL — one diagonal Gaussian over the 19 MFCC
 * dimensions of generic speech (mean over 39 other voices: macOS `say` voices
 * + pitch-shifted wearer notes). It is the null model
 * the log-likelihood ratio subtracts; it is a reading of "any voice", not a
 * speaker, and it never changes.
 */
export const VOICEPRINT_UBM: { mean: number[]; variance: number[] } = {
  mean: [
    12.3375, -13.3385, 1.8829, -4.5832, -2.3157, -2.217, -2.1334, 1.7355, -3.2443, 2.5279, -2.5127, 0.5526, -0.2921,
    -1.5652, -0.7926, -1.4095, -0.4633, -0.2651, -0.0151,
  ],
  variance: [
    2285.7791, 460.2239, 231.8782, 133.9849, 119.4212, 93.7191, 62.8051, 42.4039, 48.9012, 29.2252, 25.7151, 21.2065,
    21.3774, 20.1663, 20.8282, 20.6038, 20.4577, 12.1948, 8.6515,
  ],
};

/* ------------------------- feature extraction ------------------------- */

/** One utterance's voiced-frame MFCCs. */
export interface VoiceSample {
  /** per voiced frame, c1…c19 (each a 19-number vector) */
  frames: number[][];
  /** estimated median pitch (Hz) of the voiced frames — a reading, not a rule */
  f0Hz?: number;
}

function quantile(values: number[], q: number): number {
  if (values.length === 0) return 0;
  const sorted = [...values].sort((a, b) => a - b);
  const idx = Math.max(0, Math.min(sorted.length - 1, Math.floor(q * (sorted.length - 1))));
  return sorted[idx]!;
}

/**
 * The median pitch (Hz) of the voiced frames of a 16 kHz utterance — an
 * autocorrelation peak over lags 60…320 (50…267 Hz), frames 40 ms / hop 20 ms.
 */
export function estimateF0(x: Float64Array, sampleRate = VOICEPRINT_SAMPLE_RATE): number | null {
  const frame = Math.round(0.04 * sampleRate);
  const hop = Math.round(0.02 * sampleRate);
  if (x.length < frame) return null;
  const rmsAll: number[] = [];
  for (let start = 0; start + frame <= x.length; start += hop) {
    let sum = 0;
    for (let i = 0; i < frame; i++) sum += x[start + i]! * x[start + i]!;
    rmsAll.push(Math.sqrt(sum / frame));
  }
  const threshold = Math.max(quantile(rmsAll, 0.7), 0.003);
  const f0s: number[] = [];
  const minLag = 60;
  const maxLag = 320;
  for (let start = 0; start + frame <= x.length; start += hop) {
    let energy = 0;
    for (let i = 0; i < frame; i++) energy += x[start + i]! * x[start + i]!;
    if (Math.sqrt(energy / frame) < threshold) continue;
    let mean = 0;
    for (let i = 0; i < frame; i++) mean += x[start + i]!;
    mean /= frame;
    const fr = new Float64Array(frame);
    for (let i = 0; i < frame; i++) fr[i] = x[start + i]! - mean;
    let ac0 = 0;
    for (let i = 0; i < frame; i++) ac0 += fr[i]! * fr[i]!;
    if (ac0 <= 0) continue;
    let bestLag = -1;
    let bestVal = 0;
    for (let lag = minLag; lag < maxLag && lag < frame; lag++) {
      let s = 0;
      for (let i = 0; i + lag < frame; i++) s += fr[i]! * fr[i + lag]!;
      const v = s / ac0;
      if (v > bestVal) {
        bestVal = v;
        bestLag = lag;
      }
    }
    if (bestLag > 0 && bestVal > 0.3) f0s.push(sampleRate / bestLag);
  }
  if (f0s.length === 0) return null;
  f0s.sort((a, b) => a - b);
  const mid = Math.floor(f0s.length / 2);
  return f0s.length % 2 ? f0s[mid]! : (f0s[mid - 1]! + f0s[mid]!) / 2;
}

/** Extract the voiced-frame MFCC vectors of one utterance (null when too little voice). */
export function extractVoiceSample(pcm: Int16Array, sampleRate = VOICEPRINT_SAMPLE_RATE): VoiceSample | null {
  if (pcm.length === 0) return null;
  const samples = sampleRate === VOICEPRINT_SAMPLE_RATE ? pcm : resamplePcm16(pcm, sampleRate, VOICEPRINT_SAMPLE_RATE);
  if (samples.length < FRAME * 5) return null;
  const x = new Float64Array(samples.length);
  for (let i = 0; i < samples.length; i++) x[i] = samples[i]! / 32768;

  // pre-emphasis: x[0], x[i] − 0.97·x[i−1]
  const pe = new Float64Array(x.length);
  pe[0] = x[0]!;
  for (let i = 1; i < x.length; i++) pe[i] = x[i]! - 0.97 * x[i - 1]!;

  const nFrames = 1 + Math.floor((pe.length - FRAME) / HOP);
  if (nFrames < 5) return null;
  const rmsList: number[] = [];
  for (let f = 0; f < nFrames; f++) {
    const start = f * HOP;
    let sum = 0;
    for (let i = 0; i < FRAME; i++) sum += pe[start + i]! * pe[start + i]!;
    rmsList.push(Math.sqrt(sum / FRAME));
  }
  const threshold = Math.max(quantile(rmsList, 0.7), 0.003);
  let voiced: boolean[] = rmsList.map((v) => v > threshold);
  if (voiced.filter(Boolean).length < 10) voiced = rmsList.map((v) => v > 0.003);
  const voicedIdx: number[] = [];
  for (let f = 0; f < nFrames; f++) if (voiced[f]) voicedIdx.push(f);
  if (voicedIdx.length < 5) return null;

  const nBins = NFFT / 2 + 1;
  const re = new Float64Array(NFFT);
  const im = new Float64Array(NFFT);
  const power = new Float64Array(nBins);
  const frames: number[][] = [];
  for (const f of voicedIdx) {
    const start = f * HOP;
    re.fill(0);
    im.fill(0);
    for (let i = 0; i < FRAME; i++) re[i] = pe[start + i]! * HAMMING[i]!;
    fft(re, im);
    for (let k = 0; k < nBins; k++) power[k] = re[k]! * re[k]! + im[k]! * im[k]!;
    const ceps = new Array<number>(N_CEPS).fill(0);
    for (let m = 0; m < N_MELS; m++) {
      const fbRow = MEL_FB[m]!;
      let e = 0;
      for (let b = 0; b < nBins; b++) e += power[b]! * fbRow[b]!;
      const logE = Math.log(e + 1e-9);
      for (let k = 1; k < N_MFCC_OUT; k++) ceps[k - 1]! += logE * DCT[k]![m]!;
    }
    frames.push(ceps);
  }
  const f0 = estimateF0(x);
  return { frames, ...(f0 !== null ? { f0Hz: f0 } : {}) };
}

/* ----------------------------- Gaussian model -------------------------- */

export interface GaussianModel {
  mean: number[];
  variance: number[];
}

/** Weighted mean/variance of a set of samples' frames (one Gaussian over the frame MFCCs). */
export function framesToModel(samples: readonly VoiceSample[]): GaussianModel {
  const all: number[][] = [];
  for (const s of samples) for (const f of s.frames) all.push(f);
  if (all.length === 0) throw new Error("voiceprint: no frames to fit a model");
  const dims = all[0]!.length;
  const mean = new Array<number>(dims).fill(0);
  for (const f of all) for (let d = 0; d < dims; d++) mean[d]! += f[d]!;
  for (let d = 0; d < dims; d++) mean[d]! /= all.length;
  const variance = new Array<number>(dims).fill(0);
  for (const f of all) for (let d = 0; d < dims; d++) variance[d]! += (f[d]! - mean[d]!) ** 2;
  for (let d = 0; d < dims; d++) variance[d] = variance[d]! / all.length + 1e-3;
  return { mean, variance };
}

/**
 * The log-likelihood ratio of an utterance's frames: mean over frames & dims
 * of [ NLL_ubm − NLL_wearer ] (the 0.5·log(2π) constant cancels).
 * Higher = more like the wearer's model; 0 = as likely as generic speech.
 */
export function scoreVoiceSample(sample: VoiceSample, model: GaussianModel, background: GaussianModel = VOICEPRINT_UBM): number {
  const tm = model.mean;
  const tv = model.variance;
  const bm = background.mean;
  const bv = background.variance;
  const dims = Math.min(tm.length, bm.length);
  let sum = 0;
  let count = 0;
  for (const f of sample.frames) {
    for (let d = 0; d < dims; d++) {
      const x = f[d] ?? 0;
      const llb = ((x - bm[d]!) ** 2) / bv[d]! + Math.log(bv[d]!);
      const llt = ((x - tm[d]!) ** 2) / tv[d]! + Math.log(tv[d]!);
      sum += llb - llt;
      count += 1;
    }
  }
  return count === 0 ? -Infinity : sum / count;
}

/* ----------------------------- profile --------------------------------- */

export interface VoiceprintProfile {
  version: 2;
  /** the wearer's label — a matched row shows `name`, any other voice `not ${name}` */
  name: string;
  dimensions: number;
  /** the wearer's frame-level MFCC Gaussian */
  model: GaussianModel;
  /** LLR at or above this = the wearer's voice (measured default 0.07) */
  threshold: number;
  /** enrollment utterances folded into the model */
  count: number;
  /** total enrollment frames the model was fitted on */
  frames: number;
  createdAt: string;
  updatedAt: string;
  /** median pitch of the enrollment (Hz) — a reading, not a rule */
  f0Hz?: number;
}

/** The measured default threshold (see the header). */
export const VOICEPRINT_DEFAULT_THRESHOLD = 0.07;

export interface BuildProfileOptions {
  name?: string;
  threshold?: number;
  now?: () => Date;
}

export interface ProfileDiagnostics {
  /** each enrollment sample scored against the model fitted WITHOUT it */
  scores: number[];
  min: number;
  median: number;
  max: number;
}

/**
 * Leave-one-out scores of an enrollment set: each sample is scored against
 * the model fitted on the other samples (the reading the threshold is picked
 * from — O(frames), from per-sample sums, not a refit per sample).
 */
export function leaveOneOutScores(samples: readonly VoiceSample[]): ProfileDiagnostics {
  if (samples.length < 2) return { scores: [], min: 0, median: 0, max: 0 };
  const dims = samples[0]!.frames[0]?.length ?? VOICEPRINT_DIMS;
  const total = new Array<number>(dims).fill(0);
  const totalSq = new Array<number>(dims).fill(0);
  let totalN = 0;
  const sums = samples.map((s) => {
    const sum = new Array<number>(dims).fill(0);
    const sq = new Array<number>(dims).fill(0);
    for (const f of s.frames) for (let d = 0; d < dims; d++) {
      const x = f[d] ?? 0;
      sum[d]! += x;
      sq[d]! += x * x;
    }
    return { sum, sq, n: s.frames.length };
  });
  for (let i = 0; i < samples.length; i++) {
    for (let d = 0; d < dims; d++) {
      total[d]! += sums[i]!.sum[d]!;
      totalSq[d]! += sums[i]!.sq[d]!;
    }
    totalN += sums[i]!.n;
  }
  const scores: number[] = [];
  for (let i = 0; i < samples.length; i++) {
    const n = totalN - sums[i]!.n;
    if (n <= 0) continue;
    const mean = new Array<number>(dims).fill(0);
    const variance = new Array<number>(dims).fill(0);
    for (let d = 0; d < dims; d++) {
      mean[d] = (total[d]! - sums[i]!.sum[d]!) / n;
      const m2 = (totalSq[d]! - sums[i]!.sq[d]!) / n;
      variance[d] = Math.max(0, m2 - mean[d]! * mean[d]!) + 1e-3;
    }
    scores.push(scoreVoiceSample(samples[i]!, { mean, variance }));
  }
  const sorted = [...scores].sort((a, b) => a - b);
  const min = sorted[0] ?? 0;
  const max = sorted[sorted.length - 1] ?? 0;
  const median = sorted.length % 2 ? sorted[Math.floor(sorted.length / 2)]! : (sorted[sorted.length / 2 - 1]! + sorted[sorted.length / 2]!) / 2;
  return { scores, min, median, max };
}

/**
 * Build a voiceprint profile from enrollment samples: the wearer's Gaussian
 * model over every voiced frame of every sample, the measured default
 * threshold (or an explicit one), and the count / median pitch reading.
 */
export function buildProfile(samples: readonly VoiceSample[], options: BuildProfileOptions = {}): VoiceprintProfile {
  if (samples.length === 0) throw new Error("voiceprint: need at least one enrollment sample");
  const model = framesToModel(samples);
  const frames = samples.reduce((n, s) => n + s.frames.length, 0);
  const now = (options.now ?? (() => new Date()))().toISOString();
  const f0s = samples
    .map((s) => s.f0Hz)
    .filter((x): x is number => typeof x === "number" && x > 0)
    .sort((a, b) => a - b);
  const f0Hz = f0s.length ? f0s[Math.floor(f0s.length / 2)] : undefined;
  return {
    version: 2,
    name: options.name ?? "wearer",
    dimensions: model.mean.length,
    model,
    threshold: options.threshold !== undefined ? options.threshold : VOICEPRINT_DEFAULT_THRESHOLD,
    count: samples.length,
    frames,
    createdAt: now,
    updatedAt: now,
    ...(f0Hz !== undefined ? { f0Hz: Math.round(f0Hz * 10) / 10 } : {}),
  };
}

/**
 * Fold one matched sample into the wearer's Gaussian model (a slow EMA, alpha
 * 0.05) so the print follows a changed voice.
 *
 * THE VARIANCE IS THE WITHIN-UTTERANCE VARIANCE ONLY — an EMA of the sample's
 * own frame variance, capped at the UBM's (generic speech is the widest a
 * wearer's model may get). An earlier version also added the mixture term
 * alpha*(1-alpha)*(newMean-oldMean)^2 on every fold: repeated folds turn that
 * into a random walk over the BETWEEN-utterance spread, so two alternating
 * voices (the wearer + a video playing through the speakers, 2026-12-24)
 * widened the model until every voice cleared the threshold — a false accept
 * was folded in, widened it further, and the score of the video's own clips
 * went 0.01 -> 0.24 in three minutes (16 folds) until nothing was `not the wearer`.
 * Within-utterance variance is stable under repetition; that is what the
 * score's LLR was calibrated on.
 */
export function updateProfile(
  profile: VoiceprintProfile,
  sample: VoiceSample,
  alpha = 0.05,
  now: () => Date = () => new Date(),
): VoiceprintProfile {
  if (sample.frames.length === 0) return profile;
  const fresh = framesToModel([sample]);
  const dims = profile.model.mean.length;
  const mean = new Array<number>(dims).fill(0);
  const variance = new Array<number>(dims).fill(0);
  for (let d = 0; d < dims; d++) {
    const oldMean = profile.model.mean[d]!;
    const oldVar = profile.model.variance[d]!;
    const newMean = fresh.mean[d]!;
    const newVar = fresh.variance[d]!;
    mean[d] = (1 - alpha) * oldMean + alpha * newMean;
    const nextVar = (1 - alpha) * oldVar + alpha * newVar;
    const ceiling = VOICEPRINT_UBM.variance[d];
    variance[d] = Math.max(1e-3, ceiling !== undefined ? Math.min(nextVar, ceiling) : nextVar);
  }
  return {
    ...profile,
    model: { mean, variance },
    count: profile.count + 1,
    frames: profile.frames + sample.frames.length,
    updatedAt: now().toISOString(),
  };
}

export function readVoiceprintProfile(path: string): VoiceprintProfile | null {
  if (!existsSync(path)) return null;
  try {
    const obj = JSON.parse(readFileSync(path, "utf8")) as Partial<VoiceprintProfile>;
    if (!obj || obj.version !== 2) return null;
    const model = obj.model;
    if (!model || !Array.isArray(model.mean) || !Array.isArray(model.variance)) return null;
    if (typeof obj.threshold !== "number" || typeof obj.name !== "string" || typeof obj.count !== "number") return null;
    return {
      version: 2,
      name: obj.name,
      dimensions: obj.dimensions ?? model.mean.length,
      model: { mean: model.mean, variance: model.variance },
      threshold: obj.threshold,
      count: obj.count,
      frames: obj.frames ?? 0,
      createdAt: obj.createdAt ?? obj.updatedAt ?? "",
      updatedAt: obj.updatedAt ?? obj.createdAt ?? "",
      ...(typeof obj.f0Hz === "number" ? { f0Hz: obj.f0Hz } : {}),
    };
  } catch {
    return null;
  }
}

export function writeVoiceprintProfile(path: string, profile: VoiceprintProfile): void {
  mkdirSync(dirname(path), { recursive: true });
  const tmp = `${path}.tmp-${process.pid}`;
  writeFileSync(tmp, `${JSON.stringify(profile, null, 2)}\n`, "utf8");
  renameSync(tmp, path);
}

/* -------------------------- the matcher -------------------------------- */

export interface VoiceIdResult {
  /** the profile's label: the wearer's name on a match, `not ${name}` otherwise */
  speaker: string;
  /** the log-likelihood ratio (higher = more like the wearer) */
  score: number;
  match: boolean;
}

/** What RoomListener needs from a voiceprint: grade an utterance, and learn from a match. */
export interface VoiceprintMatcher {
  identify(pcm: Int16Array, sampleRate: number): VoiceIdResult | null;
  learn?(pcm: Int16Array, sampleRate: number): void;
}

export interface VoiceprintIdentifierOptions {
  /** when set, every adaptive update is written back to this profile file (single-profile use) */
  profilePath?: string;
  /** when set, the enrolled profiles are re-read from this directory whenever it changes (a new speaker enrolled) */
  profilesDir?: string;
  /** EMA weight of one matched utterance folded into the model (default 0.05) */
  alpha?: number;
  now?: () => Date;
}

/** The fallback label for a voice that matches NO enrolled speaker when several are enrolled. */
export const VOICEPRINT_UNKNOWN_SPEAKER = "unknown";

/**
 * Grades microphone utterances against EVERY enrolled speaker profile (the
 * wearer + any additional enrolled speaker). The best-scoring
 * profile decides: if it clears its own threshold the utterance is labelled
 * with THAT speaker's name (`match: true`); otherwise it is `unknown` (or
 * `not <wearer>` when only one profile is enrolled) and `match: false`.
 * `learn` only ever folds an utterance into the profile that ALREADY matched —
 * a false accept never becomes a print.
 */
export class VoiceprintIdentifier implements VoiceprintMatcher {
  private entries: LoadedVoiceprintProfile[];
  private readonly profilesDir?: string;
  private dirMtimeMs = -1;
  private readonly alpha: number;
  private readonly now: () => Date;

  constructor(profiles: VoiceprintProfile | readonly VoiceprintProfile[], options: VoiceprintIdentifierOptions = {}) {
    const list = Array.isArray(profiles) ? [...profiles] : [profiles as VoiceprintProfile];
    this.entries = list.map((profile) => ({ path: options.profilePath ?? "", profile }));
    this.profilesDir = options.profilesDir;
    this.alpha = options.alpha ?? 0.05;
    this.now = options.now ?? (() => new Date());
    this.refresh();
  }

  /** the wearer's profile (the first enrolled speaker) */
  get current(): VoiceprintProfile {
    return this.entries[0]!.profile;
  }

  /** every enrolled speaker's profile */
  get profiles(): VoiceprintProfile[] {
    return this.entries.map((e) => e.profile);
  }

  /** re-read the profiles dir when it changed — a newly enrolled speaker is picked up without a restart */
  private refresh(): void {
    if (!this.profilesDir) return;
    try {
      const st = statSync(this.profilesDir);
      if (st.mtimeMs === this.dirMtimeMs) return;
      const loaded = readVoiceprintProfilesFromDir(this.profilesDir);
      this.dirMtimeMs = st.mtimeMs;
      if (loaded.length > 0) this.entries = loaded;
    } catch {
      // a missing/unreadable dir leaves the profiles we already hold
    }
  }

  private bestOf(sample: VoiceSample): { index: number; score: number; match: boolean } | null {
    let best: { index: number; score: number; match: boolean } | null = null;
    for (let i = 0; i < this.entries.length; i++) {
      const profile = this.entries[i]!.profile;
      const score = Math.round(scoreVoiceSample(sample, profile.model) * 10_000) / 10_000;
      if (!best || score > best.score) best = { index: i, score, match: score >= profile.threshold };
    }
    return best;
  }

  identify(pcm: Int16Array, sampleRate = VOICEPRINT_SAMPLE_RATE): VoiceIdResult | null {
    this.refresh();
    if (this.entries.length === 0) return null;
    const sample = extractVoiceSample(pcm, sampleRate);
    if (!sample) return null;
    const best = this.bestOf(sample);
    if (!best) return null;
    const entry = this.entries[best.index]!;
    const speaker = best.match
      ? entry.profile.name
      : this.entries.length > 1
        ? VOICEPRINT_UNKNOWN_SPEAKER
        : `not ${entry.profile.name}`;
    return { speaker, score: best.score, match: best.match };
  }

  learn(pcm: Int16Array, sampleRate = VOICEPRINT_SAMPLE_RATE): void {
    this.refresh();
    if (this.entries.length === 0) return;
    const sample = extractVoiceSample(pcm, sampleRate);
    if (!sample) return;
    const best = this.bestOf(sample);
    if (!best || !best.match) return;
    const entry = this.entries[best.index]!;
    const next = updateProfile(entry.profile, sample, this.alpha, this.now);
    this.entries[best.index] = { path: entry.path, profile: next };
    if (entry.path) {
      try {
        writeVoiceprintProfile(entry.path, next);
      } catch {
        // a failed profile write must never take the listener down
      }
    }
  }
}
