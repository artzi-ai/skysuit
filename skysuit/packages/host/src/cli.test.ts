import test from "node:test";
import assert from "node:assert/strict";
import { DRIVER_KINDS, parseArgs } from "./cli.js";

test("parseArgs: --driver picks the turn engine for this turn", () => {
  const opts = parseArgs(["--driver", "claude", "look at the screen"]);
  assert.equal(opts.driver, "claude");
  assert.equal(opts.utterance, "look at the screen");
  assert.equal(opts.json, false);
  assert.deepEqual([...DRIVER_KINDS], ["loop", "pi", "codex", "claude"]);
});

test("parseArgs: --driver refuses a missing or unknown kind", () => {
  assert.throws(() => parseArgs(["--driver"]), /--driver needs a value/);
  assert.throws(() => parseArgs(["--driver", "gpt", "hi"]), /unknown driver 'gpt'/);
});

test("parseArgs: no --driver leaves the config's agent.driver in charge", () => {
  const opts = parseArgs(["--root", "/tmp/x", "hi"]);
  assert.equal(opts.driver, undefined);
  assert.equal(opts.root, "/tmp/x");
});
