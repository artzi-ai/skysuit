import test from "node:test";
import assert from "node:assert/strict";
import { existsSync, mkdirSync, mkdtempSync, readFileSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import type { LiveTranscriptFeed, TranscriptEntry } from "@skysuit/contracts";
import type { DriverApproval } from "@skysuit/agent";
import type { Host } from "./host.js";
import {
  acknowledgeEntry,
  addressedEntries,
  entryKey,
  parseHostdArgs,
  readLiveFeed,
  resolveHostRoot,
  startHostd,
} from "./hostd.js";

function tempRoot(): string {
  return mkdtempSync(join(tmpdir(), "skysuit-hostd-"));
}

function entry(over: Partial<TranscriptEntry> = {}): TranscriptEntry {
  const at = over.at ?? "2026-12-23T12:00:00.000Z";
  return {
    at,
    sourceId: over.sourceId ?? "mic",
    sourceKind: over.sourceKind ?? "microphone",
    startedAt: at,
    endedAt: at,
    text: over.text ?? "Skysuit, draw a box",
    ...over,
  };
}

function writeFeed(file: string, entries: TranscriptEntry[]): void {
  const feed: LiveTranscriptFeed = { at: "2026-12-23T12:00:00.000Z", entries };
  mkdirSync(join(file, ".."), { recursive: true });
  writeFileSync(file, JSON.stringify(feed));
}

/** A fake host: records the utterances it was handed; turns settle immediately. */
function fakeHost(turns: string[]): { host: Host; calls: string[] } {
  const calls: string[] = [];
  const host = {
    turn: async (utterance: string) => {
      turns.push(utterance);
      calls.push(utterance);
      return {
        at: "2026-12-23T12:00:01.000Z",
        utterance,
        reply: "done",
        annotations: [],
        toolCalls: [],
        stopRequested: false,
        elapsedMs: 5,
      };
    },
    close: async () => {},
  } as unknown as Host;
  return { host, calls };
}

test("addressedEntries: only the un-acknowledged act entries — never an interim, echo, event, or the agent's own row", () => {
  const kept = entry({ at: "2026-12-23T12:00:01.000Z", text: "Skysuit, look", mark: { act: true, by: "name", at: "2026-12-23T12:00:01.000Z" } });
  const entries: TranscriptEntry[] = [
    entry({ text: "just talking" }), // unmarked
    kept,
    entry({ at: "2026-12-23T12:00:02.000Z", text: "ack", mark: { act: false, acknowledged: true, by: "wearer", at: "2026-12-23T12:00:02.000Z" } }),
    entry({ at: "2026-12-23T12:00:03.000Z", text: "Skysuit, ack", mark: { act: true, acknowledged: true, by: "wearer", at: "2026-12-23T12:00:03.000Z" } }),
    entry({ at: "2026-12-23T12:00:04.000Z", text: "Skysuit", mark: { act: true, by: "name", at: "2026-12-23T12:00:04.000Z" }, interim: true }),
    entry({ at: "2026-12-23T12:00:05.000Z", text: "Skysuit", mark: { act: true, by: "name", at: "2026-12-23T12:00:05.000Z" }, echo: true }),
    entry({ at: "2026-12-23T12:00:06.000Z", text: "*cough*", mark: { act: true, by: "name", at: "2026-12-23T12:00:06.000Z" }, event: "cough" }),
    entry({ at: "2026-12-23T12:00:07.000Z", text: "Skysuit, hey", sourceKind: "agent" as unknown as TranscriptEntry["sourceKind"], mark: { act: true, by: "name", at: "2026-12-23T12:00:07.000Z" } }),
  ];
  assert.deepEqual(addressedEntries(entries).map(entryKey), [entryKey(kept)]);
});

test("addressedEntries: a typed chat line (device + `act` by chat) is addressed; an unmarked typed line is not ", () => {
  const device: TranscriptEntry["device"] = { id: "mac-demo", name: "Mac chat", role: "host", platform: "macOS" };
  const chat = entry({
    at: "2026-12-25T10:00:00.000Z",
    sourceId: "mac-demo",
    sourceKind: "device",
    device,
    text: "hello agent",
    mark: { act: true, by: "chat", reason: "typed in the chat window", at: "2026-12-25T10:00:00.000Z" },
  });
  const plain = entry({ at: "2026-12-25T10:00:01.000Z", sourceId: "mac-demo", sourceKind: "device", device, text: "shown, never turned" });
  assert.deepEqual(addressedEntries([plain, chat]).map(entryKey), [entryKey(chat)]);
});

test("startHostd: seeds the ring at start (a pre-existing mark is not the host's), then turns ONE addressed utterance and acknowledges it", async () => {
  const root = tempRoot();
  const config = join(root, "config", "skysuit.config.json");
  mkdirSync(join(root, "config"), { recursive: true });
  writeFileSync(config, JSON.stringify({ directories: { data: "./data" } }));
  const feed = join(root, "data", "transcript", "live.json");
  const before = entry({ at: "2026-12-23T11:59:00.000Z", text: "Skysuit, before the host", mark: { act: true, by: "name", at: "2026-12-23T11:59:00.000Z" } });
  writeFeed(feed, [before]);

  const turns: string[] = [];
  const { host } = fakeHost(turns);
  const logs: string[] = [];
  const handle = await startHostd({
    root,
    pollMs: 60_000,
    log: (line) => logs.push(line),
    openHost: async () => host,
  });
  try {
    assert.equal(handle.feedPath, feed);
    // the pre-existing addressed row is acknowledged as skipped at boot, so the
    // timings HUD's QUEUE does not count a
    // phantom ask the host will never act on
    const skipped = readLiveFeed(feed).find((e) => entryKey(e) === entryKey(before))!;
    assert.equal(skipped.mark?.act, false);
    assert.equal(skipped.mark?.acknowledged, true);
    assert.match(String(skipped.mark?.reason), /skipped/);
    assert.equal(await handle.pollOnce(), false, "the ring as it stood at start is not acted on");

    const addressed = entry({
      at: "2026-12-23T12:00:10.000Z",
      text: "Skysuit, draw a box",
      mark: { act: true, by: "name", reason: 'heard "Skysuit"', at: "2026-12-23T12:00:10.000Z" },
    });
    writeFeed(feed, [before, addressed]);
    assert.equal(await handle.pollOnce(), true);
    assert.deepEqual(turns, ["Skysuit, draw a box"]);

    // the ring entry is acknowledged in the wire's mark-handled shape
    const after = readLiveFeed(feed).find((e) => entryKey(e) === entryKey(addressed))!;
    assert.equal(after.mark?.act, false);
    assert.equal(after.mark?.acknowledged, true);
    assert.equal(after.mark?.by, "agent");

    // one pass = one turn; the same entry is never turned twice
    assert.equal(await handle.pollOnce(), false);
    assert.equal(turns.length, 1);
    assert.ok(logs.some((l) => l.includes("hostd: turn — Skysuit, draw a box")));
  } finally {
    handle.stop();
  }
});

test("startHostd: one turn at a time — a second marked utterance waits for the first, then lands in order", async () => {
  const root = tempRoot();
  const feed = join(root, "data", "transcript", "live.json");
  writeFeed(feed, []);
  const turns: string[] = [];
  const { host } = fakeHost(turns);
  const handle = await startHostd({ root, pollMs: 60_000, quiet: true, feedPath: feed, openHost: async () => host });
  try {
    const a = entry({ at: "2026-12-23T12:00:10.000Z", text: "first", mark: { act: true, by: "name", at: "2026-12-23T12:00:10.000Z" } });
    const b = entry({ at: "2026-12-23T12:00:11.000Z", text: "second", mark: { act: true, by: "name", at: "2026-12-23T12:00:11.000Z" } });
    writeFeed(feed, [a, b]);
    // two polls fired back-to-back: the second returns immediately while the first is in flight
    const [first, second] = await Promise.all([handle.pollOnce(), handle.pollOnce()]);
    assert.equal(first, true);
    assert.equal(second, false);
    assert.deepEqual(turns, ["first"]);
    assert.equal(await handle.pollOnce(), true);
    assert.deepEqual(turns, ["first", "second"]);
  } finally {
    handle.stop();
  }
});

test("startHostd: a failed turn is acknowledged (no loop) and the daemon keeps watching", async () => {
  const root = tempRoot();
  const feed = join(root, "data", "transcript", "live.json");
  writeFeed(feed, []);
  const logs: string[] = [];
  let attempts = 0;
  const host = {
    turn: async () => {
      attempts += 1;
      throw new Error("no API key");
    },
    close: async () => {},
  } as unknown as Host;
  const handle = await startHostd({
    root,
    pollMs: 60_000,
    feedPath: feed,
    log: (line) => logs.push(line),
    openHost: async () => host,
  });
  try {
    writeFeed(feed, [entry({ at: "2026-12-23T12:00:10.000Z", text: "Skysuit, hi", mark: { act: true, by: "name", at: "2026-12-23T12:00:10.000Z" } })]);
    assert.equal(await handle.pollOnce(), true);
    assert.equal(attempts, 1);
    assert.ok(logs.some((l) => l.includes("hostd: turn failed — no API key")));
    assert.equal(await handle.pollOnce(), false);
    assert.equal(attempts, 1);
  } finally {
    handle.stop();
  }
});

test("acknowledgeEntry: a missing entry or feed answers false, never throws", () => {
  const root = tempRoot();
  const feed = join(root, "live.json");
  assert.equal(acknowledgeEntry(feed, { at: "x", sourceId: "y" }), false);
  writeFeed(feed, [entry({ at: "2026-12-23T12:00:10.000Z" })]);
  assert.equal(acknowledgeEntry(feed, { at: "nope", sourceId: "mic" }), false);
  assert.equal(acknowledgeEntry(feed, { at: "2026-12-23T12:00:10.000Z", sourceId: "mic" }), true);
  assert.equal(readLiveFeed(feed)[0]!.mark?.acknowledged, true);
});

test("readLiveFeed: a missing or garbled feed reads as empty", () => {
  const root = tempRoot();
  assert.deepEqual(readLiveFeed(join(root, "nope.json")), []);
  const bad = join(root, "bad.json");
  writeFileSync(bad, "{not json");
  assert.deepEqual(readLiveFeed(bad), []);
});

test("resolveHostRoot: a bundled Resources root resolves to the Skysuit home; a source checkout stays put", () => {
  const root = tempRoot();
  assert.equal(resolveHostRoot(root, { SKYSUIT_HOME: join(root, "home") }), root);
  mkdirSync(join(root, "skysuit", "packages"), { recursive: true });
  assert.equal(resolveHostRoot(root, { SKYSUIT_HOME: join(root, "home") }), join(root, "home"));
});

test("parseHostdArgs: --root/--config/--poll-ms/--run-ms/--quiet, unknown option throws", () => {
  const parsed = parseHostdArgs(["--root", "/r", "--config", "/c.json", "--poll-ms", "250", "--quiet"]);
  assert.equal(parsed.root, "/r");
  assert.equal(parsed.configPath, "/c.json");
  assert.equal(parsed.pollMs, 250);
  assert.equal(parsed.quiet, true);
  assert.throws(() => parseHostdArgs(["--nope"]), /unknown option/);
  assert.throws(() => parseHostdArgs(["--poll-ms", "0"]), /positive/);
});

test("hostd.ts is the daemon the bundle carries (the CLI entry is guarded, not an import side-effect)", async () => {
  const raw = readFileSync(new URL("./hostd.ts", import.meta.url), "utf8");
  assert.match(raw, /pathToFileURL\(entry\)/);
  assert.match(raw, /mark\?\.act !== true/);
});

/** A host whose driver exposes approval cards the test drives by hand. */
function approvalHost(initial: DriverApproval[] = []): {
  host: Host;
  calls: Array<[string, boolean, boolean | undefined]>;
  setCards(cards: DriverApproval[]): void;
  cards(): DriverApproval[];
} {
  let cards = [...initial];
  const calls: Array<[string, boolean, boolean | undefined]> = [];
  const host = {
    turn: async (utterance: string) => ({
      at: "2026-12-23T12:00:01.000Z",
      utterance,
      reply: "done",
      annotations: [],
      toolCalls: [],
      stopRequested: false,
      elapsedMs: 5,
    }),
    close: async () => {},
    approvals: () => cards,
    approve: async (id: string, accept: boolean, always?: boolean) => {
      calls.push([id, accept, always]);
      if (!cards.some((card) => card.id === id)) return false;
      cards = cards.filter((card) => card.id !== id);
      return true;
    },
  } as unknown as Host;
  return { host, calls, setCards: (next) => (cards = next), cards: () => cards };
}

test("startHostd approval bridge: mirrors a pending card to approvals.json, takes the app's answer, clears the file", async () => {
  const root = tempRoot();
  const config = join(root, "config", "skysuit.config.json");
  mkdirSync(join(root, "config"), { recursive: true });
  writeFileSync(config, JSON.stringify({ directories: { data: "./data" } }));
  const feed = join(root, "data", "transcript", "live.json");
  writeFeed(feed, []);

  const fake = approvalHost();
  const logs: string[] = [];
  const handle = await startHostd({
    root,
    pollMs: 60_000,
    log: (line) => logs.push(line),
    openHost: async () => fake.host,
  });
  try {
    assert.equal(handle.approvalsPath, join(root, "data", "approvals.json"));
    // the host exists only after the first turn — before it, the bridge mirrors nothing
    writeFeed(feed, [entry({ at: "2026-12-23T12:00:10.000Z", mark: { act: true, by: "name", at: "2026-12-23T12:00:10.000Z" } })]);
    assert.equal(await handle.pollOnce(), true);

    // the driver raises a card mid-turn: the app's approvals.json now names it
    fake.setCards([
      {
        id: "claude:1",
        kind: "claude/permission",
        command: "Bash",
        reason: "Claude asked to run a command",
        details: '{"command":"python x.py"}',
        always: "persistent",
      },
    ]);
    await handle.syncApprovals();
    const mirrored = JSON.parse(readFileSync(join(root, "data", "approvals.json"), "utf8"));
    assert.equal(mirrored.approvals.length, 1);
    assert.equal(mirrored.approvals[0].id, "claude:1");
    assert.equal(mirrored.approvals[0].command, "Bash");

    // the app answers Allow once: approve(id, true, false) — the card is cleared and the file removed
    const answer = join(root, "data", "approval-answer.json");
    writeFileSync(answer, JSON.stringify({ id: "claude:1", accept: true }));
    await handle.syncApprovals();
    assert.deepEqual(fake.calls, [["claude:1", true, false]]);
    assert.equal(existsSync(answer), false);
    assert.deepEqual(JSON.parse(readFileSync(join(root, "data", "approvals.json"), "utf8")).approvals, []);
    assert.ok(logs.some((l) => l.includes("hostd: approval claude:1 — once")));
  } finally {
    handle.stop();
  }
});

test("startHostd approval bridge: Deny reaches approve(false); a stale answer is a logged no-op, never a throw", async () => {
  const root = tempRoot();
  const config = join(root, "config", "skysuit.config.json");
  mkdirSync(join(root, "config"), { recursive: true });
  writeFileSync(config, JSON.stringify({ directories: { data: "./data" } }));
  const feed = join(root, "data", "transcript", "live.json");
  writeFeed(feed, []);

  const fake = approvalHost([
    { id: "claude:2", kind: "claude/permission", command: "Bash", always: null },
  ]);
  const logs: string[] = [];
  const handle = await startHostd({
    root,
    pollMs: 60_000,
    log: (line) => logs.push(line),
    openHost: async () => fake.host,
  });
  try {
    writeFeed(feed, [entry({ at: "2026-12-23T12:00:10.000Z", mark: { act: true, by: "name", at: "2026-12-23T12:00:10.000Z" } })]);
    assert.equal(await handle.pollOnce(), true);

    const answer = join(root, "data", "approval-answer.json");
    writeFileSync(answer, JSON.stringify({ id: "claude:2", accept: false }));
    await handle.syncApprovals();
    assert.deepEqual(fake.calls, [["claude:2", false, false]]);
    assert.ok(logs.some((l) => l.includes("hostd: approval claude:2 — denied")));

    // the card is already gone: the answer is consumed (file removed) and nothing breaks
    writeFileSync(answer, JSON.stringify({ id: "claude:2", accept: true }));
    await handle.syncApprovals();
    assert.equal(existsSync(answer), false);
    assert.ok(logs.some((l) => l.includes("hostd: approval claude:2 — once (no longer pending)")));
  } finally {
    handle.stop();
  }
});

test("startHostd journals its own lines into session.jsonl: turn-start, settle with ms, turn-failed (the debug view's stream)", async () => {
  const root = tempRoot();
  const feed = join(root, "data", "transcript", "live.json");
  writeFeed(feed, []);
  const turns: string[] = [];
  const { host } = fakeHost(turns);
  const handle = await startHostd({ root, pollMs: 60_000, quiet: true, feedPath: feed, openHost: async () => host });
  const journal = (dir: string): Array<Record<string, unknown>> =>
    readFileSync(join(dir, "data", "session.jsonl"), "utf8")
      .split("\n")
      .filter(Boolean)
      .map((l) => JSON.parse(l) as Record<string, unknown>);
  try {
    writeFeed(feed, [entry({ at: "2026-12-23T12:00:10.000Z", text: "Skysuit, hi", mark: { act: true, by: "name", at: "2026-12-23T12:00:10.000Z" } })]);
    assert.equal(await handle.pollOnce(), true);
    const lines = journal(root).filter((r) => r.kind === "hostd");
    assert.deepEqual(lines.map((r) => r.event), ["turn-start", "settle"]);
    assert.equal(lines[0]!.text, "Skysuit, hi");
    assert.equal(lines[1]!.reply, "done");
    assert.equal(lines[1]!.toolCalls, 0);
    assert.equal(lines[1]!.ms, 5);
    assert.equal(typeof lines[0]!.at, "string");
  } finally {
    handle.stop();
  }

  // a failed turn leaves its own line too — the turn-start opens it, turn-failed closes it
  const badRoot = tempRoot();
  const badFeed = join(badRoot, "data", "transcript", "live.json");
  writeFeed(badFeed, []);
  const failing = {
    turn: async () => {
      throw new Error("no API key");
    },
    close: async () => {},
  } as unknown as Host;
  const handle2 = await startHostd({ root: badRoot, pollMs: 60_000, quiet: true, feedPath: badFeed, openHost: async () => failing });
  try {
    writeFeed(badFeed, [entry({ at: "2026-12-23T12:00:10.000Z", text: "Skysuit, hi", mark: { act: true, by: "name", at: "2026-12-23T12:00:10.000Z" } })]);
    assert.equal(await handle2.pollOnce(), true);
    const lines = journal(badRoot).filter((r) => r.kind === "hostd");
    assert.deepEqual(lines.map((r) => r.event), ["turn-start", "turn-failed"]);
    assert.equal(lines[1]!.error, "no API key");
  } finally {
    handle2.stop();
  }
});

/** A fake app wire (`<data>/wire.sock`): answers every request ok and records it. */
async function startWireStub(): Promise<{
  socketPath: string;
  requests: Array<{ method: string; params: Record<string, unknown> }>;
  close(): Promise<void>;
}> {
  const { createServer } = await import("node:net");
  const socketPath = join(tmpdir(), `skysuit-wire-${process.pid}-${Math.random().toString(36).slice(2, 8)}.sock`);
  const requests: Array<{ method: string; params: Record<string, unknown> }> = [];
  const server = createServer((sock) => {
    let buf = "";
    sock.setEncoding("utf8");
    sock.on("data", (chunk: string) => {
      buf += chunk;
      let nl = buf.indexOf("\n");
      while (nl >= 0) {
        const line = buf.slice(0, nl);
        buf = buf.slice(nl + 1);
        if (line.trim()) {
          const req = JSON.parse(line) as { id: string; method: string; params?: Record<string, unknown> };
          requests.push({ method: req.method, params: req.params ?? {} });
          const text = String((req.params ?? {}).text ?? "");
          sock.write(`${JSON.stringify({ id: req.id, ok: true, result: { said: text, at: "2026-12-25T10:00:03.000Z" } })}\n`);
        }
        nl = buf.indexOf("\n");
      }
    });
  });
  await new Promise<void>((resolveStart, reject) => {
    server.once("error", reject);
    server.listen(socketPath, () => resolveStart());
  });
  return { socketPath, requests, close: () => new Promise<void>((r) => server.close(() => r())) };
}

test("startHostd says the turn's reply over the app's wire `say` ", async () => {
  const root = tempRoot();
  const feed = join(root, "data", "transcript", "live.json");
  writeFeed(feed, []);
  const wire = await startWireStub();
  const host = {
    turn: async (utterance: string) => ({
      at: "2026-12-23T12:00:01.000Z",
      utterance,
      reply: "hi there",
      annotations: [],
      toolCalls: [],
      stopRequested: false,
      elapsedMs: 5,
    }),
    close: async () => {},
  } as unknown as Host;
  const handle = await startHostd({ root, pollMs: 60_000, quiet: true, feedPath: feed, wireSocket: wire.socketPath, openHost: async () => host });
  try {
    const chat = entry({
      at: "2026-12-25T10:00:00.000Z",
      sourceId: "mac-chat",
      sourceKind: "device",
      text: "hello agent",
      mark: { act: true, by: "chat", reason: "typed in the chat window", at: "2026-12-25T10:00:00.000Z" },
    });
    writeFeed(feed, [chat]);
    assert.equal(await handle.pollOnce(), true);
    assert.deepEqual(wire.requests, [
      { method: "say", params: { text: "hi there", askAt: "2026-12-25T10:00:00.000Z" } },
    ]);
  } finally {
    handle.stop();
    await wire.close();
  }
});

test("startHostd never says the reply twice — a turn that already spoke it through voice.speak stays silent", async () => {
  const root = tempRoot();
  const feed = join(root, "data", "transcript", "live.json");
  writeFeed(feed, []);
  const wire = await startWireStub();
  const host = {
    turn: async (utterance: string) => ({
      at: "2026-12-23T12:00:01.000Z",
      utterance,
      reply: "hi there",
      annotations: [],
      toolCalls: [{ name: "voice.speak", args: { text: "hi there" } }],
      stopRequested: false,
      elapsedMs: 5,
    }),
    close: async () => {},
  } as unknown as Host;
  const handle = await startHostd({ root, pollMs: 60_000, quiet: true, feedPath: feed, wireSocket: wire.socketPath, openHost: async () => host });
  try {
    writeFeed(feed, [entry({ at: "2026-12-25T10:00:10.000Z", text: "hello agent", mark: { act: true, by: "chat", at: "2026-12-25T10:00:10.000Z" } })]);
    assert.equal(await handle.pollOnce(), true);
    assert.deepEqual(wire.requests, [], "the voice.speak call already said the reply — hostd must not say it again");
  } finally {
    handle.stop();
    await wire.close();
  }
});

test("wireFirstSpeak: voice.speak rides the app's wire say, falling back to say only when the wire is unreachable", async () => {
  const { hostdWireVoice, wireFirstSpeak } = await import("./hostd.js");
  const wire = await startWireStub();
  const voice = hostdWireVoice(wire.socketPath);
  try {
    const spoken: string[] = [];
    const speak = wireFirstSpeak(voice, async (text) => {
      spoken.push(text);
    });
    await speak("the wire line");
    assert.deepEqual(wire.requests, [{ method: "say", params: { text: "the wire line" } }]);
    assert.deepEqual(spoken, [], "the wire answered — the macOS say fallback stays silent");
  } finally {
    voice.close();
    await wire.close();
  }

  // no wire there: the fallback speaks; with no fallback the tool refuses by name
  const down = hostdWireVoice(join(tmpdir(), `skysuit-wire-absent-${process.pid}.sock`));
  const spoken: string[] = [];
  await wireFirstSpeak(down, async (text) => {
    spoken.push(text);
  })("fallback line");
  assert.deepEqual(spoken, ["fallback line"]);
  await assert.rejects(() => wireFirstSpeak(down)("nowhere to say it"), /wire is unreachable/);
  down.close();
});
