/**
 * PCM helpers for the room listener: 16-bit mono WAV encoding (what whisper
 * takes), rate conversion to the ASR rate, and an RMS gate for silence.
 */

function clamp16(value: number): number {
  return value > 32767 ? 32767 : value < -32768 ? -32768 : value;
}

/** Encode 16-bit mono PCM as a RIFF/WAVE buffer. */
export function encodeWav(pcm: Int16Array, sampleRate: number): Uint8Array {
  const dataBytes = pcm.length * 2;
  const out = new Uint8Array(44 + dataBytes);
  const view = new DataView(out.buffer, out.byteOffset, out.byteLength);
  const ascii = (offset: number, text: string) => {
    for (let i = 0; i < text.length; i++) out[offset + i] = text.charCodeAt(i);
  };
  ascii(0, "RIFF");
  view.setUint32(4, 36 + dataBytes, true);
  ascii(8, "WAVE");
  ascii(12, "fmt ");
  view.setUint32(16, 16, true); // PCM fmt chunk size
  view.setUint16(20, 1, true); // format 1 = PCM
  view.setUint16(22, 1, true); // mono
  view.setUint32(24, sampleRate, true);
  view.setUint32(28, sampleRate * 2, true); // byte rate
  view.setUint16(32, 2, true); // block align
  view.setUint16(34, 16, true); // bits per sample
  ascii(36, "data");
  view.setUint32(40, dataBytes, true);
  for (let i = 0; i < pcm.length; i++) view.setInt16(44 + i * 2, pcm[i] ?? 0, true);
  return out;
}

/**
 * Convert Int16 PCM between sample rates. An integer ratio (48 kHz → 16 kHz)
 * averages the block (anti-aliased); anything else interpolates linearly.
 */
export function resamplePcm16(pcm: Int16Array, fromRate: number, toRate: number): Int16Array {
  if (!(fromRate > 0) || !(toRate > 0)) throw new Error(`invalid sample rate ${fromRate} → ${toRate}`);
  if (fromRate === toRate) return pcm.slice();
  if (fromRate % toRate === 0) {
    const factor = fromRate / toRate;
    const out = new Int16Array(Math.floor(pcm.length / factor));
    for (let i = 0; i < out.length; i++) {
      let sum = 0;
      for (let j = 0; j < factor; j++) sum += pcm[i * factor + j] ?? 0;
      out[i] = clamp16(Math.round(sum / factor));
    }
    return out;
  }
  const ratio = toRate / fromRate;
  const outLen = Math.floor(pcm.length * ratio);
  const out = new Int16Array(outLen);
  for (let i = 0; i < outLen; i++) {
    const pos = i / ratio;
    const i0 = Math.floor(pos);
    const i1 = Math.min(i0 + 1, pcm.length - 1);
    const frac = pos - i0;
    out[i] = clamp16(Math.round((pcm[i0] ?? 0) * (1 - frac) + (pcm[i1] ?? 0) * frac));
  }
  return out;
}

/** Root-mean-square amplitude of a frame (0..32767). */
export function rms(samples: Int16Array, start = 0, end = samples.length): number {
  const count = Math.max(0, end - start);
  if (count === 0) return 0;
  let sum = 0;
  for (let i = start; i < end; i++) {
    const v = samples[i] ?? 0;
    sum += v * v;
  }
  return Math.sqrt(sum / count);
}

/** A deterministic sine tone — used by tests and smoke fixtures. */
export function tonePcm(ms: number, sampleRate: number, amplitude = 8000, hz = 440): Int16Array {
  const n = Math.round((ms / 1000) * sampleRate);
  const out = new Int16Array(n);
  for (let i = 0; i < n; i++) out[i] = Math.round(amplitude * Math.sin((2 * Math.PI * hz * i) / sampleRate));
  return out;
}

/** A deterministic silent buffer. */
export function silencePcm(ms: number, sampleRate: number): Int16Array {
  return new Int16Array(Math.round((ms / 1000) * sampleRate));
}
