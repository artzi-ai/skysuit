import test from "node:test";
import assert from "node:assert/strict";
import {
  AGENT_DRIVERS,
  MAC_APP,
  MAC_IDENTIFIER,
  UsageError,
  agentCommand,
  agentSteps,
  buildSteps,
  devSteps,
  dispatch,
  macDmgStep,
  macSignSteps,
  parseArgs,
  runSteps,
  shellLine,
} from "./cli.js";

const args = (step: { cmd: string; args: string[] } | undefined): string[] => step?.args ?? [];

test("parseArgs: the command, bool flags and --dry-run", () => {
  assert.deepEqual(parseArgs(["dev"]), { command: "dev", rest: [], flags: {}, help: false, dryRun: false });
  const parsed = parseArgs(["build", "--ts-only", "--dry-run"]);
  assert.equal(parsed.command, "build");
  assert.equal(parsed.flags["ts-only"], true);
  assert.equal(parsed.dryRun, true);
});

test("parseArgs: value flags (--flag value and --flag=value) and positionals", () => {
  const mac = parseArgs(["mac:sign", "--identity", "Developer ID Application: X", "--app", "/tmp/A.app"]);
  assert.equal(mac.flags["identity"], "Developer ID Application: X");
  assert.equal(mac.flags["app"], "/tmp/A.app");

  const sign = parseArgs(["sign", "mac", "--identity=Apple Development: X"]);
  assert.deepEqual(sign.rest, ["mac"]);
  assert.equal(sign.flags["identity"], "Apple Development: X");
});

test("parseArgs: passthrough commands keep their args verbatim (no flag rejection)", () => {
  const wire = parseArgs(["wire", "state", "--json", "--socket", "/tmp/x.sock"]);
  assert.equal(wire.command, "wire");
  assert.deepEqual(wire.rest, ["state", "--json", "--socket", "/tmp/x.sock"]);
  assert.deepEqual(wire.flags, {});
});

test("parseArgs: unknown options, a value flag with no value, a bool flag with a value are errors", () => {
  assert.throws(() => parseArgs(["dev", "--nope"]), UsageError);
  assert.throws(() => parseArgs(["mac:sign", "--identity"]), UsageError);
  assert.throws(() => parseArgs(["build", "--ts-only=1"]), UsageError);
  assert.throws(() => parseArgs(["--bogus", "dev"]), UsageError);
});

test("buildSteps: default = workspace + Mac app; --ts-only / --mac-only narrow it", () => {
  const both = buildSteps({});
  assert.equal(both.length, 2);
  assert.deepEqual(args(both[0]), ["run", "build"]);
  assert.match(both[1]!.args.join(" "), /build-app\.sh$/);

  assert.deepEqual(buildSteps({ tsOnly: true }).map((s) => s.cmd), ["yarn"]);
  assert.deepEqual(buildSteps({ macOnly: true }).map((s) => s.cmd), ["bash"]);
  assert.throws(() => buildSteps({ tsOnly: true, macOnly: true }), UsageError);
});

test("devSteps: the Mac app build is always there; --no-ts drops the workspace build", () => {
  assert.equal(devSteps().length, 2);
  assert.equal(devSteps({ noTs: true }).length, 1);
  assert.match(devSteps({ noTs: true })[0]!.args.join(" "), /build-app\.sh$/);
});

test("macDmgStep: packages the built app into a DMG via package-dmg.sh (dry-run dispatches)", () => {
  const step = macDmgStep();
  assert.equal(step.cmd, "bash");
  assert.match(step.args.join(" "), /Scripts\/package-dmg\.sh$/);
  assert.equal(dispatch(["mac:dmg", "--dry-run"]), 0);
});

test("macSignSteps: default is ad-hoc with a stable designated requirement", () => {
  const steps = macSignSteps();
  assert.equal(steps.length, 3);
  const sign = args(steps[0]);
  assert.equal(steps[0]!.cmd, "codesign");
  assert.ok(sign.includes("--sign") && sign.includes("-"));
  const r = sign.indexOf("-r");
  assert.ok(r >= 0);
  assert.equal(sign[r + 1], `=designated => identifier "${MAC_IDENTIFIER}"`);
  assert.equal(sign[sign.length - 1], MAC_APP);
  assert.deepEqual(args(steps[1]).slice(0, 3), ["--verify", "--deep", "--strict"]);
});

test("macSignSteps: --identity signs with the cert (hardened runtime + timestamp), no -r requirement", () => {
  const steps = macSignSteps({ identity: "Developer ID Application: Example Signer (TEAM)" });
  const sign = args(steps[0]);
  assert.ok(sign.includes("--options") && sign.includes("runtime"));
  assert.ok(sign.includes("--timestamp"));
  assert.ok(sign.includes("--identifier") && sign.includes(MAC_IDENTIFIER));
  assert.ok(sign.includes("--sign") && sign.includes("Developer ID Application: Example Signer (TEAM)"));
  assert.ok(!sign.includes("-r"));
});

test("macSignSteps: a custom --identifier and --app propagate", () => {
  const steps = macSignSteps({ app: "/tmp/Other.app", identifier: "com.example.app" });
  assert.match(args(steps[0]).join(" "), /com\.example\.app/);
  assert.equal(args(steps[0])[args(steps[0]).length - 1], "/tmp/Other.app");
});

test("shellLine quotes words that need it (spaces) and leaves plain tokens bare", () => {
  assert.equal(shellLine({ cmd: "codesign", args: ["--sign", "Developer ID Application: X"] }),
    "codesign --sign 'Developer ID Application: X'");
  assert.equal(shellLine({ cmd: "codesign", args: ["--sign", "-"] }), "codesign --sign -");
});

test("runSteps propagates the first non-zero exit and stops the rest", () => {
  const rc = runSteps([
    { cmd: process.execPath, args: ["-e", "process.exit(3)"] },
    { cmd: process.execPath, args: ["-e", "throw new Error('must not run')"] },
  ]);
  assert.equal(rc, 3);
  assert.equal(runSteps([{ cmd: process.execPath, args: ["-e", "process.exit(0)"] }]), 0);
  assert.equal(runSteps([{ cmd: "definitely-not-a-real-binary-skysuit", args: [], label: "missing" }]), 1);
});

test("parseArgs: agent send takes the utterance positionally and --driver/--json as flags", () => {
  const parsed = parseArgs(["agent", "send", "look at the screen", "--driver", "codex", "--json"]);
  assert.equal(parsed.command, "agent");
  assert.deepEqual(parsed.rest, ["send", "look at the screen"]);
  assert.equal(parsed.flags["driver"], "codex");
  assert.equal(parsed.flags["json"], true);
});

test("agentSteps: one turn through the host CLI with the chosen driver for this send only", () => {
  assert.deepEqual([...AGENT_DRIVERS], ["loop", "pi", "codex", "claude"]);
  const step = agentSteps({ utterance: "look at the screen", driver: "codex" })[0]!;
  assert.equal(step.cmd, "yarn");
  assert.deepEqual(step.args, ["run", "turn", "look at the screen", "--driver", "codex"]);
  assert.deepEqual(agentSteps({ utterance: "hi", driver: "claude", root: "/tmp/r", config: "/tmp/c.json", json: true })[0]!.args, [
    "run", "turn", "hi", "--driver", "claude", "--root", "/tmp/r", "--config", "/tmp/c.json", "--json",
  ]);
  assert.deepEqual(agentSteps({ utterance: "hi" })[0]!.args, ["run", "turn", "hi"]);
});

test("agentSteps/agentCommand: refuse an unknown driver, an empty utterance, or a missing send", () => {
  assert.throws(() => agentSteps({ utterance: "hi", driver: "gpt" }), UsageError);
  assert.throws(() => agentSteps({ utterance: "  " }), UsageError);
  assert.throws(() => agentCommand(parseArgs(["agent", "nope"])), UsageError);
  assert.throws(() => agentCommand(parseArgs(["agent", "send", "--json"])), UsageError);
});

test("runSteps quiet skips the step banner (so --json prints only the record)", () => {
  const logs: string[] = [];
  const orig = console.log;
  console.log = (...a: unknown[]) => { logs.push(a.join(" ")); };
  try {
    assert.equal(runSteps([{ cmd: process.execPath, args: ["-e", "0"], label: "noise" }], { quiet: true }), 0);
    assert.equal(logs.length, 0);
    runSteps([{ cmd: process.execPath, args: ["-e", "0"], label: "noise" }]);
    assert.ok(logs.some((l) => l.includes("$")));
  } finally {
    console.log = orig;
  }
});
