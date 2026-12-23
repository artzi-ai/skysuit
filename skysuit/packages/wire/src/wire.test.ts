import test from "node:test";
import assert from "node:assert/strict";
import { createServer, type Server, type Socket } from "node:net";
import { mkdtempSync, mkdirSync, rmSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { WireClient, wireSocketPath } from "./client.js";
import type { WireEvent } from "./protocol.js";

/**
 * A minimal double of the Mac app's WireServer (Wire.swift) — the same JSON
 * line protocol, one seat — so the TS client is tested without the app.
 */
interface FakeWire {
  server: Server;
  close: () => void;
  push: (event: WireEvent["event"]) => void;
  calls: Array<{ method: string; params: Record<string, unknown> }>;
}

function startFakeWire(socketPath: string): Promise<FakeWire> {
  let seat: string | null = null;
  const clients = new Set<Socket>();
  const watchClients = new Set<Socket>();
  const calls: Array<{ method: string; params: Record<string, unknown> }> = [];

  const server = createServer((socket) => {
    clients.add(socket);
    socket.setEncoding("utf8");
    socket.on("close", () => {
      clients.delete(socket);
      watchClients.delete(socket);
      if (watchClients.size === 0 && seat !== null) {
        /* the seat is kept: a double is not the app's connection-drop rule */
      }
    });
    let buffer = "";
    socket.on("data", (chunk: string) => {
      buffer += chunk;
      let index: number;
      while ((index = buffer.indexOf("\n")) >= 0) {
        const line = buffer.slice(0, index).trim();
        buffer = buffer.slice(index + 1);
        if (!line) continue;
        const req = JSON.parse(line) as { id: string; method: string; params?: Record<string, unknown> };
        const params = req.params ?? {};
        calls.push({ method: req.method, params });
        const ok = (result: unknown) => socket.write(JSON.stringify({ id: req.id, ok: true, result }) + "\n");
        const fail = (error: string) => socket.write(JSON.stringify({ id: req.id, ok: false, error }) + "\n");
        switch (req.method) {
          case "ping":
            ok({ pong: true, at: "2026-12-15T14:00:00.000Z" });
            break;
          case "state":
            ok({ seat, version: "0.0.1 (build 17)", dataDir: "/tmp/data", socket: socketPath, at: "2026-12-15T14:00:00.000Z" });
            break;
          case "hello": {
            const name = String(params.name ?? "");
            if (!name) return fail("hello needs a name (params.name)");
            if (seat !== null && seat !== name) return fail(`seat taken: ${seat}`);
            seat = name;
            ok({ seat, version: "0.0.1 (build 17)", dataDir: "/tmp/data", socket: socketPath, at: "2026-12-15T14:00:00.000Z", granted: true });
            break;
          }
          case "bye": {
            const name = String(params.name ?? "");
            if (seat !== null && name && seat !== name) return fail(`seat held by ${seat} — not ${name}`);
            seat = null;
            ok({ seat: null, at: "2026-12-15T14:00:00.000Z" });
            break;
          }
          case "ledger":
            ok({
              entries: [
                { at: "2026-12-15T13:59:00.000Z", sourceId: "mic", sourceKind: "microphone", startedAt: "2026-12-15T13:58:59.000Z", endedAt: "2026-12-15T13:59:00.000Z", text: "first utterance" },
              ],
              count: 1,
              at: "2026-12-15T14:00:00.000Z",
            });
            break;
          case "say":
            ok({ said: String(params.text ?? ""), at: "2026-12-15T14:00:00.000Z" });
            break;
          case "relate":
            ok({
              related: true,
              from: String(params.from ?? ""),
              to: String(params.to ?? ""),
              at: "2026-12-15T14:00:00.000Z",
              ...(params.note !== undefined ? { note: String(params.note) } : {}),
            });
            break;
          case "stop":
            ok({ stopped: true, at: "2026-12-15T14:00:00.000Z", id: "abc123", text: "cut me" });
            break;
          case "receipts":
            ok({
              count: 1,
              receipts: [
                { id: "abc123", at: "2026-12-15T13:59:00.000Z", endedAt: "2026-12-15T13:59:01.000Z", state: "cut", text: "one two three", word: 1, spokenWords: 2, totalWords: 3, spokenText: "one two", unspokenText: "three", reason: "stop" },
              ],
            });
            break;
          case "draw":
            ok({ id: String(params.id ?? "wire-x"), kind: String(params.kind ?? ""), at: "2026-12-15T14:00:00.000Z" });
            break;
          case "observe":
            ok({ kind: String(params.kind ?? "displays"), displays: [], at: "2026-12-15T14:00:00.000Z" });
            break;
          case "mark-handled":
            ok({ marked: true, at: String(params.at ?? ""), sourceId: String(params.sourceId ?? ""), mark: { act: Boolean(params.act), by: String(params.by ?? "agent"), at: "2026-12-15T14:00:00.000Z" } });
            break;
          case "watch":
            watchClients.add(socket);
            ok({ watching: true, entries: [], count: 0, at: "2026-12-15T14:00:00.000Z" });
            break;
          default:
            fail(`unknown method ${req.method}`);
        }
      }
    });
  });

  return new Promise((resolve) => {
    server.listen(socketPath, () => {
      resolve({
        server,
        calls,
        push(event) {
          for (const s of watchClients) s.write(JSON.stringify({ event }) + "\n");
        },
        close() {
          for (const c of clients) c.destroy();
          server.close();
        },
      });
    });
  });
}

function tempSocket(): { dir: string; socket: string } {
  const dir = mkdtempSync("/tmp/sw-wire-ts-");
  return { dir, socket: join(dir, "wire.sock") };
}

test("hello takes the ONE seat; a second name is refused by name", async () => {
  const { dir, socket } = tempSocket();
  const fake = await startFakeWire(socket);
  try {
    const a = new WireClient({ socketPath: socket });
    const first = await a.hello("desk · skysuit");
    assert.equal(first.seat, "desk · skysuit");
    assert.equal(first.granted, true);

    const b = new WireClient({ socketPath: socket });
    await assert.rejects(() => b.hello("built-in"), /seat taken: desk · skysuit/);

    // the holder can re-hello
    const again = await a.hello("desk · skysuit");
    assert.equal(again.seat, "desk · skysuit");

    await a.bye("desk · skysuit");
    const second = await b.hello("built-in");
    assert.equal(second.seat, "built-in");
    a.close();
    b.close();
  } finally {
    fake.close();
    rmSync(dir, { recursive: true, force: true });
  }
});

test("the client methods carry their params on the wire", async () => {
  const { dir, socket } = tempSocket();
  const fake = await startFakeWire(socket);
  try {
    const c = new WireClient({ socketPath: socket });
    const pong = await c.ping();
    assert.equal(pong.pong, true);

    const state = await c.state();
    assert.equal(state.seat, null);
    assert.match(state.version, /^0\.0\.1 \(build \d+\)$/);

    const ledger = await c.ledger({ limit: 3 });
    assert.equal(ledger.count, 1);
    assert.equal(ledger.entries[0]?.text, "first utterance");
    assert.deepEqual(fake.calls.find((x) => x.method === "ledger")?.params, { limit: 3 });

    const said = await c.say("on it");
    assert.equal(said.said, "on it");
    assert.deepEqual(fake.calls.find((x) => x.method === "say")?.params, { text: "on it" });

    // the ask instant rides on the say (the time it took since the message
    // that asked)
    await c.say("done", { askAt: "2026-12-15T21:45:47.963Z" });
    const askSays = fake.calls.filter((x) => x.method === "say");
    assert.deepEqual(askSays[askSays.length - 1]?.params, {
      text: "done",
      askAt: "2026-12-15T21:45:47.963Z",
    });

    // all the original messages that caused one reply ride as askAts
    await c.say("done", {
      askAt: "2026-12-15T21:45:47.963Z",
      askAts: ["2026-12-15T21:45:47.963Z", "2026-12-15T21:46:02.000Z"],
    });
    const listSays = fake.calls.filter((x) => x.method === "say");
    assert.deepEqual(listSays[listSays.length - 1]?.params, {
      text: "done",
      askAt: "2026-12-15T21:45:47.963Z",
      askAts: ["2026-12-15T21:45:47.963Z", "2026-12-15T21:46:02.000Z"],
    });

    const related = await c.relate({ from: "aaaaaa", to: "bbbbbb", note: "same run" });
    assert.equal(related.related, true);
    assert.equal(related.from, "aaaaaa");
    assert.equal(related.to, "bbbbbb");
    assert.deepEqual(fake.calls.find((x) => x.method === "relate")?.params, {
      from: "aaaaaa",
      to: "bbbbbb",
      note: "same run",
    });

    const stopped = await c.stop();
    assert.equal(stopped.stopped, true);
    assert.equal(stopped.id, "abc123");
    assert.deepEqual(fake.calls.find((x) => x.method === "stop")?.params, {});

    const receipts = await c.receipts({ id: "abc123", limit: 5 });
    assert.equal(receipts.count, 1);
    assert.equal(receipts.receipts[0]?.state, "cut");
    assert.equal(receipts.receipts[0]?.unspokenText, "three");
    assert.deepEqual(fake.calls.find((x) => x.method === "receipts")?.params, { id: "abc123", limit: 5 });

    const drawn = await c.draw({ kind: "rect", id: "wire-1", rect: { x: 1, y: 2, width: 3, height: 4 } });
    assert.equal(drawn.id, "wire-1");
    assert.equal(fake.calls.find((x) => x.method === "draw")?.params["kind"], "rect");

    const obs = await c.observe({ kind: "screenshot" });
    assert.equal(obs["kind"], "screenshot");
    assert.equal(fake.calls.find((x) => x.method === "observe")?.params["kind"], "screenshot");

    const marked = await c.markHandled({ at: "2026-12-15T13:59:00.000Z", sourceId: "mic", by: "skysuit", reason: "handled" });
    assert.equal(marked.marked, true);
    assert.equal(marked.mark.by, "skysuit");
    const markCall = fake.calls.find((x) => x.method === "mark-handled");
    assert.equal(markCall?.params["at"], "2026-12-15T13:59:00.000Z");
    assert.equal(markCall?.params["sourceId"], "mic");

    // ACKNOWLEDGED: taken into account, not acted on — the flag rides mark-handled
    await c.markHandled({ at: "2026-12-15T13:59:30.000Z", sourceId: "mic", acknowledged: true, by: "skysuit" });
    const ackCall = fake.calls.filter((x) => x.method === "mark-handled").at(-1);
    assert.equal(ackCall?.params["acknowledged"], true);

    // an error response rejects with its message
    await assert.rejects(() => c.request("bogus"), /unknown method bogus/);
    c.close();
  } finally {
    fake.close();
    rmSync(dir, { recursive: true, force: true });
  }
});

test("watch subscribes and receives dated events (context OUT)", async () => {
  const { dir, socket } = tempSocket();
  const fake = await startFakeWire(socket);
  try {
    const c = new WireClient({ socketPath: socket });
    const events: WireEvent[] = [];
    const sub = await c.watch((ev) => events.push(ev));
    assert.equal(sub.watching, true);
    fake.push({
      type: "utterance",
      at: "2026-12-15T14:00:10.000Z",
      entry: {
        at: "2026-12-15T14:00:10.000Z",
        sourceId: "mic",
        sourceKind: "microphone",
        startedAt: "2026-12-15T14:00:09.000Z",
        endedAt: "2026-12-15T14:00:10.000Z",
        text: "hello there",
      },
    });
    await new Promise((r) => setTimeout(r, 50));
    assert.equal(events.length, 1);
    assert.equal(events[0]?.event.type, "utterance");
    assert.equal(events[0]?.event.entry?.text, "hello there");
    c.close();
  } finally {
    fake.close();
    rmSync(dir, { recursive: true, force: true });
  }
});

test("wireSocketPath reads directories.data from the config (else ./data)", () => {
  const root = mkdtempSync("/tmp/sw-wire-root-");
  try {
    assert.equal(wireSocketPath(root), join(root, "data", "wire.sock"));
    mkdirSync(join(root, "config"), { recursive: true });
    writeFileSync(
      join(root, "config", "skysuit.config.json"),
      JSON.stringify({ directories: { data: "./runtime" } }) + "\n"
    );
    assert.equal(wireSocketPath(root), join(root, "runtime", "wire.sock"));
  } finally {
    rmSync(root, { recursive: true, force: true });
  }
});

test("a missing socket rejects with a named error", async () => {
  const { dir, socket } = tempSocket();
  const c = new WireClient({ socketPath: socket, timeoutMs: 2000 });
  await assert.rejects(() => c.ping(), /could not connect/);
  c.close();
  rmSync(dir, { recursive: true, force: true });
});
