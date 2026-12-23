import test from "node:test";
import assert from "node:assert/strict";
import type { AgentConfig, AgentToolContext } from "@skysuit/contracts";
import { createBuiltinTools, selectTools, type SkinsInput } from "./tools.js";

const CONFIG: AgentConfig = {
  name: "Skysuit",
  skin: "default",
  limits: { maxTurnsPerWake: 1, contextBudgetChars: 0 },
  memory: { capChars: 400 },
};

function ctx(): AgentToolContext {
  return { config: CONFIG, now: "2026-12-24T10:00:00Z", record: () => {} };
}

test("skins.list / skins.export / skins.submit are skins-family tools and reach the host impl", async () => {
  const calls: SkinsInput[] = [];
  const tools = createBuiltinTools({
    skins: async (input) => {
      calls.push(input);
      if (input.action === "list") return { ok: true, items: [{ id: "hal-9000-r", name: "HAL", version: "1.0.0", dir: "/tmp/hal" }] };
      if (input.action === "export")
        return { ok: true, path: "/tmp/hal/hal-9000-r-1.0.1.skysuit", id: "hal-9000-r", version: "1.0.1", bytes: 1234 };
      return { ok: true, id: "hal-9000-r", version: "1.0.1", unreviewed: true, url: "https://skysuit.artzi.ai/skins/hal-9000-r" };
    },
  });
  for (const name of ["skins.list", "skins.export", "skins.submit"]) {
    const tool = tools.find((t) => t.name === name);
    assert.ok(tool, `${name} is a built-in tool`);
    assert.equal(tool!.family, "skins");
    assert.equal(selectTools(tools, ["skins"]).some((t) => t.name === name), true);
    assert.equal(selectTools(tools, ["see"]).some((t) => t.name === name), false);
  }

  const list = await tools.find((t) => t.name === "skins.list")!.run({}, ctx());
  assert.equal((list as { items?: unknown[] }).items?.length, 1);

  const exported = await tools
    .find((t) => t.name === "skins.export")!
    .run({ dir: "/tmp/hal", id: "hal-9000-r", author: "Skysuit", bump: true }, ctx());
  assert.equal((exported as { path?: string }).path, "/tmp/hal/hal-9000-r-1.0.1.skysuit");

  const submitted = await tools
    .find((t) => t.name === "skins.submit")!
    .run({ path: "/tmp/hal/hal-9000-r-1.0.1.skysuit" }, ctx());
  assert.equal((submitted as { unreviewed?: boolean }).unreviewed, true);

  assert.deepEqual(calls, [
    { action: "list" },
    { action: "export", dir: "/tmp/hal", id: "hal-9000-r", author: "Skysuit", bump: true },
    { action: "submit", path: "/tmp/hal/hal-9000-r-1.0.1.skysuit" },
  ]);
});

test("skins.submit requires a path and the tools refuse without a host impl", async () => {
  const wired = createBuiltinTools({ skins: async () => ({ ok: true }) });
  await assert.rejects(() => wired.find((t) => t.name === "skins.submit")!.run({}, ctx()), /needs the path/);
  for (const name of ["skins.list", "skins.export", "skins.submit"]) {
    const unwired = createBuiltinTools({}).find((t) => t.name === name)!;
    await assert.rejects(() => unwired.run({ path: "/tmp/x.skysuit" }, ctx()), /not wired/);
  }
});
