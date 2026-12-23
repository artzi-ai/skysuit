import test from "node:test";
import assert from "node:assert/strict";
import { createServer, type Server } from "node:http";
import { mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import {
  linkCandidates,
  linkTokenPath,
  postLinkReply,
  readLinkToken,
  resolveLinkBase,
} from "./link-door.js";

/** A minimal double of the link door: every route needs Authorization: Bearer <token>. */
function startFakeLink(token: string): Promise<{ server: Server; port: number; seen: Array<{ path: string; auth?: string }>; close: () => Promise<void> }> {
  const seen: Array<{ path: string; auth?: string }> = [];
  const server = createServer((req, res) => {
    seen.push({ path: req.url ?? "", ...(req.headers.authorization ? { auth: req.headers.authorization } : {}) });
    const ok = req.headers.authorization === `Bearer ${token}`;
    if (!ok) {
      res.writeHead(401, { "content-type": "application/json" });
      res.end(JSON.stringify({ ok: false, error: "the link is password-protected" }));
      return;
    }
    if (req.method === "GET" && req.url === "/state") {
      res.writeHead(200, { "content-type": "application/json" });
      res.end(JSON.stringify({ ok: true, suit: { state: "idle" } }));
      return;
    }
    if (req.method === "POST" && req.url === "/reply") {
      let body = "";
      req.on("data", (c: Buffer) => (body += c.toString("utf8")));
      req.on("end", () => {
        res.writeHead(200, { "content-type": "application/json" });
        res.end(JSON.stringify({ ok: true, reply: JSON.parse(body) }));
      });
      return;
    }
    res.writeHead(404);
    res.end();
  });
  return new Promise((resolve) => {
    server.listen(0, "127.0.0.1", () => {
      const addr = server.address();
      const port = typeof addr === "object" && addr ? addr.port : 0;
      resolve({ server, port, seen, close: () => new Promise<void>((r) => server.close(() => r())) });
    });
  });
}

test("linkCandidates: an explicit --link is used verbatim; else loopback then the tailnet IPv4", () => {
  assert.deepEqual(linkCandidates({ link: "http://10.0.0.5:8790/", tailnetIp: "100.1.2.3" }), ["http://10.0.0.5:8790"]);
  assert.deepEqual(linkCandidates({ port: 9000, tailnetIp: "100.1.2.3" }), ["http://127.0.0.1:9000", "http://100.1.2.3:9000"]);
  assert.deepEqual(linkCandidates({ tailnetIp: null }), ["http://127.0.0.1:8790"]);
});

test("readLinkToken reads <data>/link-token trimmed, null when absent", () => {
  const dir = mkdtempSync(join(tmpdir(), "link-token-"));
  try {
    assert.equal(readLinkToken(dir), null);
    assert.equal(readLinkToken(undefined), null);
    writeFileSync(linkTokenPath(dir), "  the-door-token\n", { mode: 0o600 });
    assert.equal(readLinkToken(dir), "the-door-token");
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});

test("resolveLinkBase picks the candidate that answers 200 to /state with the door's token", async () => {
  const dir = mkdtempSync(join(tmpdir(), "link-door-"));
  const link = await startFakeLink("tok-123");
  try {
    writeFileSync(linkTokenPath(dir), "tok-123\n", { mode: 0o600 });
    const base = await resolveLinkBase({ port: link.port, dataDir: dir, tailnetIp: null });
    assert.equal(base, `http://127.0.0.1:${link.port}`);
    assert.equal(link.seen[0]?.path, "/state");
    assert.equal(link.seen[0]?.auth, "Bearer tok-123");
  } finally {
    await link.close();
    rmSync(dir, { recursive: true, force: true });
  }
});

test("resolveLinkBase falls back to the tailnet candidate when loopback is closed", async () => {
  // the tailnet probe is an unreachable TEST-NET address: the fallback names it, never a silent default
  const base = await resolveLinkBase({ port: 9, dataDir: undefined, tailnetIp: "192.0.2.1", timeoutMs: 120 });
  assert.equal(base, "http://192.0.2.1:9");
});

test("postLinkReply sends the door's token; a wrong token is refused 401", async () => {
  const link = await startFakeLink("tok-123");
  try {
    const got = (await postLinkReply({
      base: `http://127.0.0.1:${link.port}`,
      device: "mac-demo",
      text: "hello",
      token: "tok-123",
    })) as { ok: boolean; reply: { device: string; text: string } };
    assert.equal(got.ok, true);
    assert.equal(got.reply.device, "mac-demo");
    assert.equal(got.reply.text, "hello");
    await assert.rejects(
      postLinkReply({ base: `http://127.0.0.1:${link.port}`, device: "mac-demo", text: "hello", token: "wrong" }),
      /refused 401/,
    );
    await assert.rejects(
      postLinkReply({ base: `http://127.0.0.1:${link.port}`, device: "mac-demo", text: "hello" }),
      /refused 401/,
    );
  } finally {
    await link.close();
  }
});
