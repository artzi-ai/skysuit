import test from "node:test";
import assert from "node:assert/strict";
import { mkdirSync, mkdtempSync, readFileSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { createHost, type Host } from "./host.js";
import { startHostd } from "./hostd.js";
import { computeLocalTimings, journalTurns, sampleKeyUsage, writeLocalTimings } from "./timings.js";

function tempData(): string {
  const dir = mkdtempSync(join(tmpdir(), "skysuit-timings-"));
  mkdirSync(join(dir, "transcript"), { recursive: true });
  return dir;
}

function jsonl(file: string, rows: Array<Record<string, unknown>>): void {
  writeFileSync(file, `${rows.map((r) => JSON.stringify(r)).join("\n")}\n`);
}

function feed(file: string, entries: Array<Record<string, unknown>>): void {
  writeFileSync(file, JSON.stringify({ at: "2026-12-25T10:00:00.000Z", entries }));
}

const typedEntry = {
  at: "2026-12-25T10:00:00.000Z",
  sourceId: "mac-chat",
  sourceKind: "device",
  startedAt: "2026-12-25T10:00:00.000Z",
  endedAt: "2026-12-25T10:00:00.000Z",
  text: "hello agent",
  // after hostd acknowledges the ring entry its mark reads by "agent" — the typed
  // shape is the entry's own (device, one instant), not the mark's `by`
  mark: { act: false, acknowledged: true, by: "agent", reason: "handled by the in-app host", at: "2026-12-25T10:00:04.000Z" },
};

test("journalTurns: pairs wake → settle, leaves an unsettled wake open", () => {
  const turns = journalTurns([
    { at: "2026-12-25T10:00:01.000Z", kind: "wake", utterance: "hello" },
    { at: "2026-12-25T10:00:01.100Z", kind: "utterance", chars: 5 },
    { at: "2026-12-25T10:00:03.000Z", kind: "settle", reply: "hi there", toolCalls: 0 },
    { at: "2026-12-25T10:01:00.000Z", kind: "wake", utterance: "again" },
  ]);
  assert.equal(turns.length, 2);
  assert.deepEqual(turns[0], { wakeAt: "2026-12-25T10:00:01.000Z", utterance: "hello", settleAt: "2026-12-25T10:00:03.000Z", reply: "hi there" });
  assert.deepEqual(turns[1], { wakeAt: "2026-12-25T10:01:00.000Z", utterance: "again", settleAt: null, reply: null });
});

test("computeLocalTimings: a typed chat turn — no catchMs, wait wake−at, reply settle−wake, render voice−settle, total to the voice end", () => {
  const data = tempData();
  feed(join(data, "transcript", "live.json"), [typedEntry]);
  feed(join(data, "transcript", "agent.json"), [
    { at: "2026-12-25T10:00:03.050Z", sourceId: "skysuit", sourceKind: "agent", startedAt: "2026-12-25T10:00:03.050Z", endedAt: "2026-12-25T10:00:03.050Z", text: "hi there" },
  ]);
  jsonl(join(data, "transcript", "spoken.jsonl"), [{ at: "2026-12-25T10:00:03.450Z", text: "hi there", durationMs: 1500 }]);
  jsonl(join(data, "session.jsonl"), [
    { at: "2026-12-25T10:00:01.200Z", kind: "wake", utterance: "hello agent" },
    { at: "2026-12-25T10:00:03.400Z", kind: "settle", reply: "hi there", toolCalls: 0 },
  ]);

  const out = computeLocalTimings({ dataDir: data, now: new Date("2026-12-25T10:05:00.000Z") });
  assert.equal(out.turns.length, 1);
  const t = out.turns[0]!;
  assert.equal(t.key, "2026-12-25T10:00:00.000Z|mac-chat");
  assert.equal(t.text, "hello agent");
  assert.equal(t.at, "2026-12-25T10:00:00.000Z");
  assert.equal(t.endedAt, "2026-12-25T10:00:00.000Z");
  assert.equal(t.bootAt, "2026-12-25T10:00:01.200Z");
  assert.equal(t.sayAt, "2026-12-25T10:00:03.050Z");
  assert.equal(t.voiceAt, "2026-12-25T10:00:03.450Z");
  assert.equal(t.voiceMs, 1500);
  assert.equal(t.state, "spoken");
  assert.deepEqual(t.legs, { catchMs: null, waitMs: 1200, replyMs: 2200, renderMs: 50, totalMs: 4950 });
  assert.equal(out.avg.n, 1);
  assert.equal(out.avg.waitMs, 1200);
  assert.equal(out.avg.totalMs, 4950);
  assert.equal(out.avg.catchMs, null);
});

test("computeLocalTimings: a spoken mic turn measures the ASR catch (at − endedAt) and a turn with no voice/reply keeps nulls", () => {
  const data = tempData();
  feed(join(data, "transcript", "live.json"), [
    {
      at: "2026-12-25T10:00:00.600Z",
      sourceId: "mic",
      sourceKind: "microphone",
      startedAt: "2026-12-25T09:59:57.000Z",
      endedAt: "2026-12-25T09:59:59.800Z",
      text: "Skysuit, hello",
    },
  ]);
  jsonl(join(data, "session.jsonl"), [
    { at: "2026-12-25T10:00:01.000Z", kind: "wake", utterance: "Skysuit, hello" },
    { at: "2026-12-25T10:00:02.000Z", kind: "settle", reply: "hi", toolCalls: 0 },
    { at: "2026-12-25T10:03:00.000Z", kind: "wake", utterance: "still thinking" },
  ]);

  const out = computeLocalTimings({ dataDir: data });
  // newest first: the open turn, then the settled one
  assert.equal(out.turns.length, 2);
  // newest first: the open turn has no settle and no utterance row in the ring,
  // so only bootAt is known — its legs are null, never a zero
  const open = out.turns[0]!;
  assert.equal(open.bootAt, "2026-12-25T10:03:00.000Z");
  assert.equal(open.sayAt, null);
  assert.equal(open.state, "booted");
  assert.deepEqual(open.legs, { catchMs: null, waitMs: null, replyMs: null, renderMs: null, totalMs: null });
  const t = out.turns[1]!;
  assert.equal(t.legs.catchMs, 800);
  assert.equal(t.legs.waitMs, 400);
  assert.equal(t.legs.replyMs, 1000);
  assert.equal(t.legs.renderMs, null);
  assert.equal(t.legs.totalMs, 1400, "no voice: the settle ends the turn (settle − utterance.at)");
  assert.equal(t.state, "replied");
  assert.equal(out.avg.n, 1, "only a turn with a totalMs counts in the average");
});

test("writeLocalTimings: atomic write of <data>/timings.json, keeping any other writer's rows already in the file", () => {
  const data = tempData();
  const file = join(data, "timings.json");
  writeFileSync(file, JSON.stringify({ at: "2026-12-25T09:00:00.000Z", turns: [], cost: { leftUsd: 12.3 }, sparkline: { hours: 24 } }));
  jsonl(join(data, "session.jsonl"), [{ at: "2026-12-25T10:00:00.000Z", kind: "wake", utterance: "typed with no chat row" }]);
  const payload = writeLocalTimings(data, { now: new Date("2026-12-25T10:00:05.000Z") });
  assert.ok(payload);
  const written = JSON.parse(readFileSync(file, "utf8"));
  assert.equal(written.at, "2026-12-25T10:00:05.000Z");
  assert.equal(written.turns.length, 1);
  assert.equal(written.turns[0].state, "booted");
  assert.deepEqual(written.cost, { leftUsd: 12.3 }, "the other writer's ledger rows are not ours to drop");
  assert.equal(written.sparkline.hours, 24);
});

test("startHostd writes <data>/timings.json after a turn (from the journal the host keeps)", async () => {
  const root = mkdtempSync(join(tmpdir(), "skysuit-hostd-timings-"));
  mkdirSync(join(root, "config"), { recursive: true });
  writeFileSync(join(root, "config", "skysuit.config.json"), JSON.stringify({ directories: { data: "./data" } }));
  const data = join(root, "data");
  mkdirSync(join(data, "transcript"), { recursive: true });
  feed(join(data, "transcript", "live.json"), []);

  const session = join(data, "session.jsonl");
  const host = {
    turn: async (utterance: string) => {
      jsonl(session, [
        { at: "2026-12-25T10:00:01.000Z", kind: "wake", utterance },
        { at: "2026-12-25T10:00:03.000Z", kind: "settle", reply: "done", toolCalls: 0 },
      ]);
      return { at: "2026-12-25T10:00:03.000Z", utterance, reply: "done", annotations: [], toolCalls: [], stopRequested: false, elapsedMs: 5 };
    },
    close: async () => {},
  } as unknown as Host;

  const handle = await startHostd({ root, pollMs: 60_000, log: () => {}, openHost: async () => host });
  try {
    const chat = {
      at: "2026-12-25T10:00:00.000Z",
      sourceId: "mac-chat",
      sourceKind: "device",
      startedAt: "2026-12-25T10:00:00.000Z",
      endedAt: "2026-12-25T10:00:00.000Z",
      text: "hello agent",
      mark: { act: true, by: "chat", at: "2026-12-25T10:00:00.000Z" },
    };
    feed(handle.feedPath, [chat]);
    assert.equal(await handle.pollOnce(), true);
    const written = JSON.parse(readFileSync(join(data, "timings.json"), "utf8"));
    assert.equal(written.turns.length, 1);
    assert.equal(written.turns[0].text, "hello agent");
    assert.equal(written.turns[0].state, "replied");
    assert.equal(written.turns[0].legs.waitMs, 1000);
    assert.equal(written.turns[0].legs.replyMs, 2000);
    assert.equal(written.turns[0].legs.catchMs, null);
  } finally {
    handle.stop();
  }
});

test("hostd + a real host turn (scripted provider): the turn lands in session.jsonl and <data>/timings.json carries its legs", async () => {
  const root = mkdtempSync(join(tmpdir(), "skysuit-hostd-realturn-"));
  mkdirSync(join(root, "config"), { recursive: true });
  writeFileSync(
    join(root, "config", "skysuit.config.json"),
    JSON.stringify({ directories: { data: "./data", plugins: "./plugins", skins: "./skins" }, memory: { file: "./data/memory.md", capChars: 8000 } }),
  );
  const data = join(root, "data");
  mkdirSync(join(data, "transcript"), { recursive: true });
  const chat = {
    at: "2026-12-25T10:00:00.000Z",
    sourceId: "mac-chat",
    sourceKind: "device",
    startedAt: "2026-12-25T10:00:00.000Z",
    endedAt: "2026-12-25T10:00:00.000Z",
    text: "hello agent",
    mark: { act: true, by: "chat", reason: "typed in the chat window", at: "2026-12-25T10:00:00.000Z" },
  };
  feed(join(data, "transcript", "live.json"), []);

  const fetchImpl = (async () =>
    new Response(JSON.stringify({ choices: [{ message: { content: "hi there" } }] }), {
      status: 200,
      headers: { "content-type": "application/json" },
    })) as typeof fetch;

  const handle = await startHostd({
    root,
    pollMs: 60_000,
    log: () => {},
    openHost: (opts) => createHost({ root: opts.root, configPath: opts.configPath, env: {}, fetch: fetchImpl, loadPlugins: false }),
  });
  try {
    feed(handle.feedPath, [chat]); // typed after hostd came up (the ring at start is seeded, not acted on)
    assert.equal(await handle.pollOnce(), true, "the typed chat line turned the real host");
    const journal = readFileSync(join(data, "session.jsonl"), "utf8").split("\n").filter(Boolean).map((l) => JSON.parse(l));
    // hostd's own lines frame the harness's turn in the same journal the debug view tails
    assert.equal(journal[0].kind, "hostd");
    assert.equal(journal[0].event, "turn-start");
    assert.equal(journal[0].text, "hello agent");
    const wake = journal.find((r) => r.kind === "wake");
    assert.equal(wake.utterance, "hello agent");
    assert.ok(journal.some((r) => r.kind === "settle" && r.reply === "hi there"));
    const settleLine = journal.find((r) => r.kind === "hostd" && r.event === "settle");
    assert.equal(settleLine.reply, "hi there");
    assert.equal(typeof settleLine.ms, "number");
    assert.equal(journal.at(-1).kind, "hostd");
    assert.equal(journal.at(-1).event, "settle");

    const written = JSON.parse(readFileSync(join(data, "timings.json"), "utf8"));
    assert.equal(written.turns.length, 1);
    const t = written.turns[0];
    assert.equal(t.text, "hello agent");
    assert.equal(t.state, "replied");
    assert.equal(t.at, "2026-12-25T10:00:00.000Z");
    assert.equal(t.legs.catchMs, null, "a typed line has no ASR catch");
    assert.equal(typeof t.legs.waitMs, "number");
    assert.equal(typeof t.legs.replyMs, "number");
    assert.ok(t.legs.replyMs >= 0);
    assert.equal(typeof t.legs.totalMs, "number");
    assert.equal(written.avg.n, 1);
    assert.equal(written.cost, undefined, "no other writer's ledger rows on a local machine");
  } finally {
    handle.stop();
  }
});

// ---- COST + SPARKLINE on an app-only machine ----------------

test("computeLocalTimings: tokensPerHour buckets the journal's model rows over the last 24 clock hours", () => {
  const data = tempData();
  const now = new Date("2026-12-25T10:05:00.000Z");
  jsonl(join(data, "session.jsonl"), [
    { at: "2026-12-25T10:00:01.000Z", kind: "wake", utterance: "hi" },
    { at: "2026-12-25T10:01:00.000Z", kind: "model", provider: "openrouter", model: "m", inputTokens: 1000, outputTokens: 100 },
    { at: "2026-12-25T09:30:00.000Z", kind: "model", provider: "openrouter", model: "m", inputTokens: 2000, outputTokens: 50 },
    { at: "2026-12-24T10:00:00.000Z", kind: "model", provider: "openrouter", model: "m", inputTokens: 9, outputTokens: 0 },
  ]);

  const out = computeLocalTimings({ dataDir: data, now });
  const sp = out.sparkline;
  assert.ok(sp, "a journal with model tokens yields a sparkline");
  assert.equal(sp.hours, 24);
  assert.equal(sp.bucketMs, 3_600_000);
  assert.equal(sp.tokensPerHour.length, 24);
  assert.equal(sp.tokensPerHour[23], 1100, "the running clock hour holds this hour's tokens");
  assert.equal(sp.tokensPerHour[22], 2050, "the previous clock hour");
  assert.equal(sp.tokensPerHour[0], 0, "no reading in that hour is 0");
  assert.ok(sp.burnUsdPerHour.every((v) => v === null), "no key ledger ⇒ no dollars, never a fake zero");
  assert.equal(out.cost, undefined, "no key ledger ⇒ no COST block");
});

test("computeLocalTimings: the key ledger gives the COST block ($/h, last 1 h) and the burn buckets", () => {
  const data = tempData();
  const now = new Date("2026-12-25T10:05:00.000Z");
  jsonl(join(data, "cost-ledger.jsonl"), [
    { at: "2026-12-25T09:05:00.000Z", usage: 1.0, limitRemaining: 4.5 },
    { at: "2026-12-25T10:05:00.000Z", usage: 1.5, limitRemaining: 4.0 },
  ]);

  const out = computeLocalTimings({ dataDir: data, now });
  assert.deepEqual(out.cost, {
    at: "2026-12-25T10:05:00.000Z",
    leftUsd: 4,
    hourlyUsd: 0.5,
    hourlyHours: 1,
    last1hUsd: 0.5,
    last3hUsd: null,
    last24hUsd: null,
  });
  const sp = out.sparkline;
  assert.ok(sp);
  assert.equal(sp.burnUsdPerHour[23], 0.04, "the running hour's dollars so far");
  assert.equal(sp.burnUsdPerHour[22], null, "an hour before the ledger begins is null");
});

test("sampleKeyUsage: one free GET /api/v1/key reading into cost-ledger.jsonl, throttled, and no-op off OpenRouter", async () => {
  const data = tempData();
  let calls = 0;
  const fetchImpl = (async (url: string, init?: RequestInit) => {
    calls++;
    assert.ok(String(url).endsWith("/api/v1/key"));
    assert.equal((init?.headers as Record<string, string>)?.authorization, "Bearer sk-test");
    return new Response(JSON.stringify({ data: { usage: 2.5, limit_remaining: 7.5 } }), { status: 200 });
  }) as unknown as typeof fetch;

  const first = await sampleKeyUsage({
    dataDir: data,
    provider: "openrouter",
    env: { OPENROUTER_API_KEY: "sk-test" },
    now: new Date("2026-12-25T10:00:00.000Z"),
    fetchImpl,
  });
  assert.deepEqual(first, { at: "2026-12-25T10:00:00.000Z", usage: 2.5, limitRemaining: 7.5 });
  const rows = readFileSync(join(data, "cost-ledger.jsonl"), "utf8").split("\n").filter(Boolean);
  assert.equal(rows.length, 1);

  // a second call 10 s later is throttled (30 s default) — no fetch, no row
  const second = await sampleKeyUsage({
    dataDir: data,
    provider: "openrouter",
    env: { OPENROUTER_API_KEY: "sk-test" },
    now: new Date("2026-12-25T10:00:10.000Z"),
    fetchImpl,
  });
  assert.equal(second, null);
  assert.equal(calls, 1);

  // a local model has no key and no bill — never fetched
  const local = await sampleKeyUsage({ dataDir: data, provider: "local", now: new Date("2026-12-25T11:00:00.000Z"), fetchImpl });
  assert.equal(local, null);
  assert.equal(calls, 1);
});

test("writeLocalTimings: a local feed (no other writer's queue/working rows) carries its own cost + sparkline into timings.json", () => {
  const data = tempData();
  const now = new Date("2026-12-25T10:05:00.000Z");
  jsonl(join(data, "session.jsonl"), [
    { at: "2026-12-25T10:01:00.000Z", kind: "model", provider: "openrouter", model: "m", inputTokens: 100, outputTokens: 10 },
  ]);
  jsonl(join(data, "cost-ledger.jsonl"), [
    { at: "2026-12-25T09:05:00.000Z", usage: 1.0, limitRemaining: 4.5 },
    { at: "2026-12-25T10:05:00.000Z", usage: 1.5, limitRemaining: 4.0 },
  ]);
  writeLocalTimings(data, { now });
  const written = JSON.parse(readFileSync(join(data, "timings.json"), "utf8"));
  assert.equal(written.cost.hourlyUsd, 0.5);
  assert.equal(written.sparkline.tokensPerHour[23], 110);
  assert.equal(written.sparkline.burnUsdPerHour[23], 0.04);
});

// ---- SPARKLINE WINDOWS: minute · second ----------

test("computeLocalTimings: the sparkline carries minute (60×1m) and second (60×1s) windows beside the hour", () => {
  const data = tempData();
  const now = new Date("2026-12-25T10:05:00.000Z");
  const nowMs = now.getTime();
  jsonl(join(data, "session.jsonl"), [
    { at: new Date(nowMs - 10_000).toISOString(), kind: "model", provider: "local", model: "m", inputTokens: 200, outputTokens: 50 },
    { at: new Date(nowMs - 25_000).toISOString(), kind: "model", provider: "local", model: "m", inputTokens: 100, outputTokens: 0 },
    { at: new Date(nowMs - 90_000).toISOString(), kind: "model", provider: "local", model: "m", inputTokens: 10_000, outputTokens: 0 },
  ]);

  const out = computeLocalTimings({ dataDir: data, now });
  const sp = out.sparkline;
  assert.ok(sp);
  assert.ok(sp.windows, "windows travel on the sparkline");
  // the DAY window: 14 buckets of one LOCAL calendar day
  assert.equal(sp.windows.day.bucketMs, 86_400_000);
  assert.equal(sp.windows.day.buckets, 14);
  assert.equal(sp.windows.day.tokensPerHour.length, 14);
  assert.equal(
    sp.windows.day.tokensPerHour.reduce((a, v) => a + (v ?? 0), 0),
    10_350,
    "the day window holds all three rows",
  );
  assert.equal(sp.windows.hour.bucketMs, 3_600_000);
  assert.equal(sp.windows.hour.buckets, 24);
  assert.deepEqual(sp.windows.hour.tokensPerHour, sp.tokensPerHour, "the hour window IS the top-level fields");
  assert.equal(sp.windows.minute.bucketMs, 60_000);
  assert.equal(sp.windows.minute.buckets, 60);
  assert.equal(sp.windows.minute.tokensPerHour.length, 60);
  // now = 10:05:00.000Z: index 59 is the running minute (10:05), 58 = 10:04, 57 = 10:03
  assert.equal(sp.windows.minute.tokensPerHour[59], 0, "no model row in this minute is 0");
  assert.equal(sp.windows.minute.tokensPerHour[58], 350, "10:04 holds both the 10 s and the 25 s row");
  assert.equal(sp.windows.minute.tokensPerHour[57], 10_000, "10:03 holds the 90 s row");
  assert.equal(sp.windows.minute.tokensPerHour[0], 0, "no row = 0, never null");
  assert.equal(sp.windows.second.bucketMs, 1_000);
  assert.equal(sp.windows.second.buckets, 60);
  assert.equal(sp.windows.second.tokensPerHour.length, 60);
  // second buckets: 59 = the current second, 50 = 10 s ago, 35 = 25 s ago; the 90 s row is out
  assert.equal(sp.windows.second.tokensPerHour[59], 0, "no model row in the current second is 0");
  assert.equal(sp.windows.second.tokensPerHour[49], 250, "10 s ago");
  assert.equal(sp.windows.second.tokensPerHour[34], 100, "25 s ago");
  assert.ok(sp.windows.second.burnUsdPerHour.every((v) => v === null), "no key ledger ⇒ no dollars in any window");
});

test("computeLocalTimings: minute/second burn only when the key ledger has a reading inside that window", () => {
  const data = tempData();
  const now = new Date("2026-12-25T10:05:30.000Z");
  const nowMs = now.getTime();
  jsonl(join(data, "session.jsonl"), [
    { at: new Date(nowMs - 5_000).toISOString(), kind: "model", provider: "openrouter", model: "m", inputTokens: 1, outputTokens: 1 },
  ]);
  // two readings inside the last minute: the spend between them is $1.00 over 40 s
  jsonl(join(data, "cost-ledger.jsonl"), [
    { at: new Date(nowMs - 50_000).toISOString(), usage: 1.0, limitRemaining: 9.0 },
    { at: new Date(nowMs - 10_000).toISOString(), usage: 2.0, limitRemaining: 8.0 },
  ]);
  const out = computeLocalTimings({ dataDir: data, now });
  const w = out.sparkline?.windows;
  assert.ok(w);
  const secSum = w.second.burnUsdPerHour.reduce<number>((a, v) => a + (v ?? 0), 0);
  assert.ok(secSum > 0.9 && secSum < 1.1, `the second window carries the $1.00 spent in the last minute (${secSum})`);
  assert.equal(w.second.burnUsdPerHour[59], null, "a bucket after the last reading is a gap, not a 0");
  // the minute bucket holding the running minute starts at 10:05:00 — half the spend lies inside it
  const minSum = w.minute.burnUsdPerHour.reduce<number>((a, v) => a + (v ?? 0), 0);
  assert.ok(minSum > 0.45 && minSum < 0.55, `the running minute bucket carries the $0.50 spent inside it (${minSum})`);
  assert.equal(w.minute.tokensPerHour[59], 2, "the 5 s row is in the running minute");
  assert.equal(w.minute.burnUsdPerHour[58], null, "a bucket that starts before the ledger begins is null, as in the hour window");

  // a STALE ledger (last reading older than the window) ⇒ minute/second burn is null, no flat zero
  const data2 = tempData();
  jsonl(join(data2, "session.jsonl"), [
    { at: new Date(nowMs - 5_000).toISOString(), kind: "model", provider: "openrouter", model: "m", inputTokens: 1, outputTokens: 1 },
  ]);
  jsonl(join(data2, "cost-ledger.jsonl"), [
    { at: new Date(nowMs - 3 * 3_600_000).toISOString(), usage: 1.0, limitRemaining: 9.0 },
    { at: new Date(nowMs - 2 * 3_600_000).toISOString(), usage: 1.4, limitRemaining: 8.6 },
  ]);
  const stale = computeLocalTimings({ dataDir: data2, now });
  assert.ok(stale.sparkline?.windows);
  assert.ok(stale.sparkline.windows.second.burnUsdPerHour.every((v) => v === null), "no reading in the last minute ⇒ null");
  assert.ok(stale.sparkline.windows.hour.burnUsdPerHour.some((v) => v !== null), "the hour window still reads its own ledger rows");
});

// ---- QUEUE + WORKING: the local host's own rows ------------------

test("computeLocalTimings: QUEUE = addressed unacknowledged ring entries, WORKING = the open hostd turn", () => {
  const data = tempData();
  const now = new Date("2026-12-25T10:00:10.000Z");
  feed(join(data, "transcript", "live.json"), [
    { at: "2026-12-25T09:59:40.000Z", sourceId: "mic", sourceKind: "microphone", text: "older handled", mark: { act: true, acknowledged: true } },
    { at: "2026-12-25T09:59:50.000Z", sourceId: "mic", sourceKind: "microphone", text: "first ask to Skysuit", mark: { act: true } },
    { at: "2026-12-25T10:00:00.000Z", sourceId: "mic", sourceKind: "microphone", text: "second ask to Skysuit", mark: { act: true } },
    { at: "2026-12-25T10:00:01.000Z", sourceId: "mic", sourceKind: "microphone", text: "not addressed", mark: { act: false } },
  ]);
  jsonl(join(data, "session.jsonl"), [
    { at: "2026-12-25T09:59:55.000Z", kind: "hostd", event: "turn-start", text: "first ask to Skysuit" },
    { at: "2026-12-25T09:59:58.000Z", kind: "assemble", messages: 3, chars: 100 },
    { at: "2026-12-25T10:00:02.000Z", kind: "tool", name: "camera.look", ms: 5 },
  ]);
  const out = computeLocalTimings({ dataDir: data, now });
  const q = out.queue;
  assert.ok(q);
  assert.equal(q.running, 1, "the open hostd turn is one running ask");
  assert.equal(q.waiting, 1, "the second addressed entry waits behind the running one");
  assert.equal(q.items.length, 1);
  assert.equal(q.items[0]!.text, "second ask to Skysuit");
  assert.equal(q.items[0]!.at, "2026-12-25T10:00:00.000Z");
  assert.match(q.items[0]!.code, /^Q[0-9A-Z]{3}$/);
  assert.equal(q.oldestAt, "2026-12-25T10:00:00.000Z");
  const w = out.working;
  assert.ok(w);
  assert.equal(w.count, 1, "one turn in flight");
  assert.equal(w.allowed, 1, "hostd runs one turn at a time");
  assert.equal(w.items[0]!.text, "first ask to Skysuit");
  assert.equal(w.items[0]!.at, "2026-12-25T09:59:55.000Z");
  assert.equal(w.items[0]!.detail, "tool camera.look", "the latest step inside the turn");
  assert.equal(w.items[0]!.priority, "P2");
});

test("computeLocalTimings: a settled turn clears WORKING; queue rows carry the ask's priority", () => {
  const data = tempData();
  const now = new Date("2026-12-25T10:05:00.000Z");
  feed(join(data, "transcript", "live.json"), [
    { at: "2026-12-25T10:04:00.000Z", sourceId: "mic", sourceKind: "microphone", text: "show the timings window bigger", mark: { act: true } },
    { at: "2026-12-25T10:04:10.000Z", sourceId: "mic", sourceKind: "microphone", text: "okay", mark: { act: true } },
    { at: "2026-12-25T10:04:20.000Z", sourceId: "mic", sourceKind: "microphone", text: "what is this thing", mark: { act: true } },
  ]);
  jsonl(join(data, "session.jsonl"), [
    { at: "2026-12-25T10:00:00.000Z", kind: "hostd", event: "turn-start", text: "an earlier ask" },
    { at: "2026-12-25T10:00:05.000Z", kind: "hostd", event: "settle", reply: "done", toolCalls: 0, ms: 5000 },
  ]);
  const out = computeLocalTimings({ dataDir: data, now });
  assert.equal(out.working!.count, 0, "no open turn ⇒ nothing in flight");
  assert.equal(out.working!.items.length, 0);
  assert.equal(out.working!.allowed, 1);
  assert.equal(out.queue!.running, 0);
  assert.equal(out.queue!.waiting, 3, "all three addressed entries wait");
  assert.deepEqual(
    out.queue!.items.map((i) => i.priority),
    ["P1", "P2", "P3"],
    "P1 screen change first, then the P2 question, chatter last",
  );
  assert.equal(out.queue!.items[0]!.text, "show the timings window bigger");
  assert.equal(out.queue!.oldestAt, "2026-12-25T10:04:00.000Z", "oldest waiting entry is the clock's origin");
  assert.equal(out.queue!.oldestMs, 60_000);
});

test("writeLocalTimings: the local queue + working reach timings.json, and rewrite; another writer's feed is kept", () => {
  const data = tempData();
  const now = new Date("2026-12-25T10:00:10.000Z");
  feed(join(data, "transcript", "live.json"), [
    { at: "2026-12-25T09:59:50.000Z", sourceId: "mic", sourceKind: "microphone", text: "Skysuit, look through the camera", mark: { act: true } },
  ]);
  jsonl(join(data, "session.jsonl"), [{ at: "2026-12-25T09:59:55.000Z", kind: "hostd", event: "turn-start", text: "Skysuit, look through the camera" }]);
  writeLocalTimings(data, { now });
  const written = JSON.parse(readFileSync(join(data, "timings.json"), "utf8"));
  assert.equal(written.working.count, 1);
  assert.equal(written.queue.running, 1);
  assert.equal(written.queue.waiting, 0);

  // the SECOND write still rewrites them (the local queue/working are not mistaken for
  // another writer's feed just because the file already carries a queue + working block)
  jsonl(join(data, "session.jsonl"), [
    { at: "2026-12-25T09:59:55.000Z", kind: "hostd", event: "turn-start", text: "Skysuit, look through the camera" },
    { at: "2026-12-25T10:00:05.000Z", kind: "hostd", event: "settle", reply: "done", toolCalls: 0, ms: 10000 },
  ]);
  writeLocalTimings(data, { now: new Date("2026-12-25T10:00:11.000Z") });
  const second = JSON.parse(readFileSync(join(data, "timings.json"), "utf8"));
  assert.equal(second.working.count, 0, "the settled turn leaves WORKING");
  assert.equal(second.queue.running, 0);

  // a feed written by another writer (its queue carries `groups`/`utterances`, it
  // writes `finished`) is NOT touched at all: that writer owns the file, and the
  // local writer's turns come from a different journal — overwriting them made the HUD
  // alternate between the two feeds.
  const otherFile = join(data, "timings.json");
  const other = {
    at: "2026-12-25T10:00:00.000Z",
    turns: [],
    queue: { at: "2026-12-25T10:00:00.000Z", waiting: 2, running: 1, groups: 3, utterances: 2, items: [] },
    working: { at: "2026-12-25T10:00:00.000Z", count: 1, allowed: 4, items: [] },
    finished: { at: "2026-12-25T10:00:00.000Z", count: 0, items: [] },
  };
  writeFileSync(otherFile, JSON.stringify(other));
  const before = readFileSync(otherFile, "utf8");
  writeLocalTimings(data, { now: new Date("2026-12-25T10:00:12.000Z") });
  const kept = JSON.parse(readFileSync(otherFile, "utf8"));
  assert.equal(kept.queue.waiting, 2, "the other writer's queue is not overwritten");
  assert.equal(kept.working.allowed, 4, "the other writer's working limit is not overwritten");
  assert.equal(kept.at, "2026-12-25T10:00:00.000Z", "the other writer's feed is left whole");
  assert.equal(readFileSync(otherFile, "utf8"), before, "another writer's feed is not rewritten at all");
});
