import { test } from "node:test";
import assert from "node:assert/strict";
import { delimiter } from "node:path";

import { parseWritableRoots, codexSandboxConfig } from "./sandbox.js";

const exists = (...have: string[]) => (p: string) => have.includes(p);

test("the network is ON by default, and an operator can turn it off", () => {
  assert.deepEqual(codexSandboxConfig({}, () => true), { sandbox_workspace_write: { network_access: true } });
  assert.deepEqual(codexSandboxConfig({ SKYSUIT_AGENT_WRITABLE_ROOTS: "   " }, () => true), { sandbox_workspace_write: { network_access: true } });
  assert.deepEqual(codexSandboxConfig({ SKYSUIT_AGENT_SANDBOX_NETWORK: "0" }, () => true), {});
  assert.deepEqual(codexSandboxConfig({ SKYSUIT_AGENT_SANDBOX_NETWORK: "0", SKYSUIT_AGENT_WRITABLE_ROOTS: "   " }, () => true), {});
});

test("declared roots become sandbox_workspace_write.writable_roots", () => {
  const cfg = codexSandboxConfig(
    { SKYSUIT_AGENT_WRITABLE_ROOTS: `/repos/a${delimiter}/repos/b` },
    exists("/repos/a", "/repos/b"),
  );
  assert.deepEqual(cfg, { sandbox_workspace_write: { writable_roots: ["/repos/a", "/repos/b"], network_access: true } });
});

test("a missing root is DROPPED and warned about, not handed to codex", () => {
  const warned: string[] = [];
  const cfg = codexSandboxConfig(
    { SKYSUIT_AGENT_WRITABLE_ROOTS: `/repos/a${delimiter}/repos/gone` },
    exists("/repos/a"),
    (m) => warned.push(m),
  );
  assert.deepEqual(cfg.sandbox_workspace_write?.writable_roots, ["/repos/a"]);
  assert.equal(warned.length, 1);
  assert.match(warned[0]!, /ignoring missing path \/repos\/gone/);
});

test("all roots missing => no ROOTS block, but the network half still stands", () => {
  const cfg = codexSandboxConfig({ SKYSUIT_AGENT_WRITABLE_ROOTS: "/nope" }, () => false, () => {});
  assert.deepEqual(cfg, { sandbox_workspace_write: { network_access: true } });
  assert.deepEqual(Object.keys(cfg.sandbox_workspace_write ?? {}), ["network_access"], "a dropped root must not become an empty list codex has to interpret");
});

test("duplicates collapse and blanks are ignored", () => {
  const { roots, dropped } = parseWritableRoots(
    `${delimiter}/repos/a${delimiter}${delimiter} /repos/a `,
    () => true,
  );
  assert.deepEqual(roots, ["/repos/a"]);
  assert.deepEqual(dropped, []);
});

test("roots are made absolute (a relative root must not depend on cwd)", () => {
  const { roots } = parseWritableRoots("relative/dir", () => true);
  assert.equal(roots.length, 1);
  assert.ok(roots[0]!.startsWith("/"));
});
