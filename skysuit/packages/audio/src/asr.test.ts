import test from "node:test";
import assert from "node:assert/strict";
import { chmodSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { NullAsr, OpenAiCompatibleAsr, WhisperCliAsr, pickAllowedLanguage } from "./asr.js";
import { encodeWav, tonePcm } from "./wav.js";
import { TranscriptStore, localDay } from "./transcript.js";
import type { TranscriptEntry } from "@skysuit/contracts";

test("NullAsr refuses by name with the two remedies", async () => {
  const asr = new NullAsr();
  await assert.rejects(() => asr.transcribe(), /no ASR engine configured — use WhisperCliAsr.*OpenAiCompatibleAsr/);
});

test("WhisperCliAsr requires a modelPath", () => {
  assert.throws(() => new WhisperCliAsr({ modelPath: "" }), /needs a modelPath/);
});

test("WhisperCliAsr runs the binary and normalises its stdout", async () => {
  const dir = mkdtempSync(join(tmpdir(), "whisper-fake-"));
  try {
    const binary = join(dir, "fake-whisper.sh");
    writeFileSync(binary, "#!/bin/sh\nprintf '  hello from whisper \\n'\n");
    chmodSync(binary, 0o755);
    const asr = new WhisperCliAsr({ modelPath: join(dir, "model.bin"), binary });
    const wav = encodeWav(tonePcm(50, 16000), 16000);
    const result = await asr.transcribe(wav);
    assert.equal(result.text, "hello from whisper");
    assert.equal(result.language, "en");
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});

test("WhisperCliAsr surfaces a non-zero exit", async () => {
  const dir = mkdtempSync(join(tmpdir(), "whisper-fake-"));
  try {
    const binary = join(dir, "fail.sh");
    writeFileSync(binary, "#!/bin/sh\necho 'bad model' >&2\nexit 3\n");
    chmodSync(binary, 0o755);
    const asr = new WhisperCliAsr({ modelPath: join(dir, "model.bin"), binary });
    await assert.rejects(() => asr.transcribe(new Uint8Array(44)), /whisper-cli exited 3: bad model/);
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});

test("OpenAiCompatibleAsr posts a multipart WAV and reads text", async () => {
  const calls: Array<{ url: string; init: RequestInit }> = [];
  const fakeFetch = (async (url: string | URL | Request, init?: RequestInit) => {
    calls.push({ url: String(url), init: init ?? {} });
    return new Response(JSON.stringify({ text: "  hi there  " }), {
      status: 200,
      headers: { "content-type": "application/json" },
    });
  }) as typeof fetch;
  const asr = new OpenAiCompatibleAsr({ url: "http://127.0.0.1:8001/v1/audio/transcriptions", model: "mlx-whisper", fetch: fakeFetch });
  const result = await asr.transcribe(encodeWav(tonePcm(10, 16000), 16000));
  assert.equal(result.text, "hi there");
  assert.equal(calls.length, 1);
  assert.equal(calls[0]!.url, "http://127.0.0.1:8001/v1/audio/transcriptions");
  const form = calls[0]!.init.body as FormData;
  assert.ok(form.get("file") instanceof Blob);
  assert.equal(form.get("model"), "mlx-whisper");
});

test("OpenAiCompatibleAsr names a non-ok status", async () => {
  const fakeFetch = (async () => new Response("upstream down", { status: 502 })) as typeof fetch;
  const asr = new OpenAiCompatibleAsr({ fetch: fakeFetch });
  await assert.rejects(() => asr.transcribe(new Uint8Array(44)), /ASR 502: upstream down/);
});

test("TranscriptStore writes one JSONL file per local day and reads it back", () => {
  const dir = mkdtempSync(join(tmpdir(), "transcript-store-"));
  try {
    const store = new TranscriptStore({ dir });
    const entry = (at: string, text: string): TranscriptEntry => ({
      at,
      sourceId: "mic",
      sourceKind: "microphone",
      startedAt: at,
      endedAt: at,
      text,
    });
    const first = entry("2026-12-15T10:00:00.000Z", "first");
    const second = entry("2026-12-15T10:00:05.000Z", "second");
    store.append(first);
    store.append(second);
    const day = localDay(first.at);
    assert.equal(store.dayFile(day).endsWith(`${day}.jsonl`), true);
    assert.deepEqual(store.readDay(day), [first, second]);
    assert.deepEqual(store.recent(1), [second]);
    assert.deepEqual(store.readDay("1999-01-01"), []);
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});

// — audio.asr.languages constrains whisper's spoken-language detection 

function whisperRecorder(dir: string, body: string): string {
  const binary = join(dir, "fake-whisper.sh");
  const log = join(dir, "args.log");
  writeFileSync(
    binary,
    `#!/bin/sh\nprintf '%s ' "$@" >> "${log}"\necho >> "${log}"\n${body}\n`,
  );
  chmodSync(binary, 0o755);
  return binary;
}

test("WhisperCliAsr: a one-language `languages` list passes -l <lang> directly (no auto-detect)", async () => {
  const dir = mkdtempSync(join(tmpdir(), "whisper-lang-"));
  try {
    const binary = whisperRecorder(dir, `printf '  shalom  \\n'`);
    const asr = new WhisperCliAsr({ modelPath: join(dir, "model.bin"), binary, languages: ["he"] });
    const result = await asr.transcribe(encodeWav(tonePcm(10, 16000), 16000));
    assert.equal(result.text, "shalom");
    assert.equal(result.language, "he");
    const calls = readFileSync(join(dir, "args.log"), "utf8").trim().split("\n");
    assert.equal(calls.length, 1);
    assert.match(calls[0]!, / -l he( |$)/);
    assert.doesNotMatch(calls[0]!, / -l auto/);
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});

test("WhisperCliAsr: several languages auto-detect (-oj) and accept a detected language in the set", async () => {
  const dir = mkdtempSync(join(tmpdir(), "whisper-lang-"));
  try {
    const body = `base=""; want=""; prev=""
for a in "$@"; do
  if [ "$prev" = "-of" ]; then base="$a"; fi
  prev="$a"
done
if [ -n "$base" ]; then printf '{"result":{"language":"iw"}}' > "$base.json"; fi
printf '  שלום עולם  \\n'`;
    const binary = whisperRecorder(dir, body);
    const asr = new WhisperCliAsr({ modelPath: join(dir, "model.bin"), binary, language: "auto", languages: ["en", "he"] });
    const result = await asr.transcribe(encodeWav(tonePcm(10, 16000), 16000));
    assert.equal(result.text, "שלום עולם");
    assert.equal(result.language, "he", "Whisper's old iw code normalises to he");
    const calls = readFileSync(join(dir, "args.log"), "utf8").trim().split("\n");
    assert.equal(calls.length, 1, "a detected language in the set is accepted — no re-run");
    assert.match(calls[0]!, / -l auto /);
    assert.match(calls[0]!, / -oj /);
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});

test("WhisperCliAsr: a detected language outside the set re-transcribes in an allowed one", async () => {
  const dir = mkdtempSync(join(tmpdir(), "whisper-lang-"));
  try {
    const body = `lang=""; prev=""; base=""
for a in "$@"; do
  if [ "$prev" = "-l" ]; then lang="$a"; fi
  if [ "$prev" = "-of" ]; then base="$a"; fi
  prev="$a"
done
if [ "$lang" = "auto" ]; then
  printf '{"result":{"language":"ru"}}' > "$base.json"
  printf '  Скайсьют который час  \\n'
else
  printf '  skysuit what time is it  \\n'
fi`;
    const binary = whisperRecorder(dir, body);
    const asr = new WhisperCliAsr({ modelPath: join(dir, "model.bin"), binary, language: "auto", languages: ["en", "he"] });
    const result = await asr.transcribe(encodeWav(tonePcm(10, 16000), 16000));
    assert.equal(result.text, "skysuit what time is it");
    assert.equal(result.language, "en");
    const calls = readFileSync(join(dir, "args.log"), "utf8").trim().split("\n");
    assert.equal(calls.length, 2, "auto first, then the allowed language");
    assert.match(calls[0]!, / -l auto /);
    assert.match(calls[1]!, / -l en( |$)/);
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});

test("WhisperCliAsr: multiple languages re-run in Hebrew when the transcript's script is Hebrew", async () => {
  const dir = mkdtempSync(join(tmpdir(), "whisper-lang-"));
  try {
    const body = `lang=""; prev=""; base=""
for a in "$@"; do
  if [ "$prev" = "-l" ]; then lang="$a"; fi
  if [ "$prev" = "-of" ]; then base="$a"; fi
  prev="$a"
done
if [ "$lang" = "auto" ]; then
  printf '{"result":{"language":"yi"}}' > "$base.json"
  printf '  שלום מה השעה  \\n'
else
  printf '  שלום מה השעה  \\n'
fi`;
    const binary = whisperRecorder(dir, body);
    const asr = new WhisperCliAsr({ modelPath: join(dir, "model.bin"), binary, language: "auto", languages: ["en", "he"] });
    const result = await asr.transcribe(encodeWav(tonePcm(10, 16000), 16000));
    assert.equal(result.language, "he");
    const calls = readFileSync(join(dir, "args.log"), "utf8").trim().split("\n");
    assert.equal(calls.length, 2);
    assert.match(calls[1]!, / -l he( |$)/);
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});

test("pickAllowedLanguage: script match first, then a Latin-script allowed language, else the first allowed", () => {
  assert.equal(pickAllowedLanguage("שלום עולם", ["en", "he"]), "he");
  assert.equal(pickAllowedLanguage("Скайсьют который час", ["he", "en"]), "en");
  assert.equal(pickAllowedLanguage("こんにちは", ["he", "ja"]), "ja");
  assert.equal(pickAllowedLanguage("שלום", ["ar", "he"]), "he");
  assert.equal(pickAllowedLanguage("ok", ["he", "ar"]), "he");
});

// — / a whisper-cli pile-up (5 children on a 9-vCPU VM, transcripts 2 m 34 s late)

test("WhisperCliAsr: at most one whisper-cli child runs at once; the rest queue (never dropped)", async () => {
  const dir = mkdtempSync(join(tmpdir(), "whisper-cap-"));
  try {
    const binary = join(dir, "slow-whisper.sh");
    const lock = join(dir, "lock");
    const seen = join(dir, "seen.log");
    writeFileSync(
      binary,
      `#!/bin/sh
mkdir -p "${lock}"
touch "${lock}/$$"
ls "${lock}" | wc -l | tr -d ' ' >> "${seen}"
sleep 0.25
rm -f "${lock}/$$"
printf '  ok  \\n'
`,
    );
    chmodSync(binary, 0o755);
    const asr = new WhisperCliAsr({ modelPath: join(dir, "model.bin"), binary });
    const wav = encodeWav(tonePcm(10, 16000), 16000);
    const results = await Promise.all([asr.transcribe(wav), asr.transcribe(wav), asr.transcribe(wav)]);
    assert.deepEqual(results.map((r) => r.text), ["ok", "ok", "ok"]);
    const counts = readFileSync(seen, "utf8").trim().split("\n").map((n) => Number(n));
    assert.equal(counts.length, 3, "all three ran — the semaphore queues, it never drops a final");
    assert.equal(Math.max(...counts), 1, "exactly one whisper-cli child at a time");
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});

test("WhisperCliAsr: a live partial (interim) is DROPPED while the slot is busy, and never queues", async () => {
  const dir = mkdtempSync(join(tmpdir(), "whisper-interim-"));
  try {
    const binary = whisperRecorder(dir, "sleep 0.3\nprintf '  words  \\n'");
    const asr = new WhisperCliAsr({ modelPath: join(dir, "model.bin"), binary });
    const wav = encodeWav(tonePcm(10, 16000), 16000);
    const final = asr.transcribe(wav);
    await new Promise((resolve) => setTimeout(resolve, 60));
    const dropped = await asr.transcribe(wav, { interim: true });
    assert.equal(dropped.text, "", "a partial asked while the slot is busy comes back empty — no child spawned");
    const text = await final;
    assert.equal(text.text, "words");
    const calls = readFileSync(join(dir, "args.log"), "utf8").trim().split("\n");
    assert.equal(calls.length, 1, "the dropped interim never ran");
    const again = await asr.transcribe(wav, { interim: true });
    assert.equal(again.text, "words", "a free slot runs the next interim");
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});
