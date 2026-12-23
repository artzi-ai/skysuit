import test from "node:test";
import assert from "node:assert/strict";
import type { WireCaller } from "./drivers/mcp.js";
import { loopWireImpls } from "./wire-impls.js";

class FakeWire implements WireCaller {
  calls: Array<{ method: string; params: Record<string, unknown> }> = [];
  async request<T = unknown>(method: string, params: Record<string, unknown> = {}): Promise<T> {
    this.calls.push({ method, params });
    if (method === "observe") {
      return { kind: "screenshot", out: "/guest/data/observations/shot.png", width: 2240, height: 1260 } as T;
    }
    return {} as T;
  }
}

test("loop wire impls: a screenshot reading carries the png as base64 `image` when the model sees images", async () => {
  const wire = new FakeWire();
  const impls = loopWireImpls({
    socketPath: "/unused",
    wire,
    image: true,
    readFile: (path) => Buffer.from(`png:${path}`),
  });
  const reading = (await impls.screenshot?.()) as Record<string, unknown>;
  assert.equal(reading.out, "/guest/data/observations/shot.png");
  assert.equal(reading.image, Buffer.from("png:/guest/data/observations/shot.png").toString("base64"));
  assert.equal(wire.calls[0]!.method, "observe");
  assert.equal(wire.calls[0]!.params.kind, "screenshot");
});

test("loop wire impls: without image the reading stays text-only; an unreadable png leaves the reading", async () => {
  const plain = loopWireImpls({ socketPath: "/unused", wire: new FakeWire() });
  const r1 = (await plain.screenshot?.()) as Record<string, unknown>;
  assert.equal(r1.image, undefined);

  const bad = loopWireImpls({
    socketPath: "/unused",
    wire: new FakeWire(),
    image: true,
    readFile: () => {
      throw new Error("ENOENT");
    },
  });
  const r2 = (await bad.screenshot?.()) as Record<string, unknown>;
  assert.equal(r2.image, undefined);
  assert.equal(r2.out, "/guest/data/observations/shot.png");
});

test("loop wire impls: imageMaxWidth shrinks the screenshot and records the image→screen scale", async () => {
  const seen: Array<{ bytes: string; maxWidth: number }> = [];
  const impls = loopWireImpls({
    socketPath: "/unused",
    wire: new FakeWire(),
    image: true,
    readFile: () => Buffer.from("FULL"),
    imageMaxWidth: 1120,
    shrink: (png, maxWidth) => {
      seen.push({ bytes: png.toString(), maxWidth });
      return { png: Buffer.from("small"), width: 1120, height: 630 };
    },
  });
  const reading = (await impls.screenshot?.()) as Record<string, unknown>;
  assert.deepEqual(seen, [{ bytes: "FULL", maxWidth: 1120 }]);
  assert.equal(reading.image, Buffer.from("small").toString("base64"));
  assert.equal(reading.imageWidth, 1120);
  assert.equal(reading.imageHeight, 630);
  assert.equal(reading.imageScale, 2); // the screen is 2240 wide, the image 1120
  // a shrinker that refuses (no sips / non-darwin) keeps the full png and sets no scale
  const refused = loopWireImpls({
    socketPath: "/unused",
    wire: new FakeWire(),
    image: true,
    readFile: () => Buffer.from("FULL"),
    imageMaxWidth: 1120,
    shrink: () => null,
  });
  const r2 = (await refused.screenshot?.()) as Record<string, unknown>;
  assert.equal(r2.image, Buffer.from("FULL").toString("base64"));
  assert.equal(r2.imageScale, undefined);
});
