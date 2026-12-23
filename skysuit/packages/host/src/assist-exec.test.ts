import test from "node:test";
import assert from "node:assert/strict";
import { existsSync, mkdirSync, mkdtempSync, readFileSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import {
  ASSIST_EXEC_FILE,
  ASSIST_RESULTS_DIR,
  assistResultFileName,
  logsWindowFromAsk,
  runAssistAction,
  shellCommandFromAsk,
  spawnCapture,
  syncAssistExec,
  truncateAssistText,
  type AssistCapture,
} from "./assist-exec.js";

function tempData(): string {
  return mkdtempSync(join(tmpdir(), "skysuit-assist-exec-"));
}

function capture(stdout: string, stderr = "", code: number | null = 0, timedOut = false): AssistCapture {
  return { code, stdout, stderr, timedOut };
}

test("shellCommandFromAsk reads a string or an object's command, and null when neither", () => {
  assert.equal(shellCommandFromAsk("ls -la"), "ls -la");
  assert.equal(shellCommandFromAsk("  pwd  "), "pwd");
  assert.equal(shellCommandFromAsk({ command: "sw_vers" }), "sw_vers");
  assert.equal(shellCommandFromAsk({ ask: "no command here" }), null);
  assert.equal(shellCommandFromAsk(""), null);
  assert.equal(shellCommandFromAsk(null), null);
});

test("logsWindowFromAsk takes a window token and defaults to 2m", () => {
  assert.equal(logsWindowFromAsk("5m"), "5m");
  assert.equal(logsWindowFromAsk({ window: "1h" }), "1h");
  assert.equal(logsWindowFromAsk("show me the wifi logs"), "2m");
  assert.equal(logsWindowFromAsk({ window: "yesterday" }), "2m");
  assert.equal(logsWindowFromAsk(null), "2m");
});

test("truncateAssistText keeps the head or the tail and marks the cut", () => {
  const text = "0123456789";
  assert.equal(truncateAssistText(text, 20, "head"), text);
  assert.match(truncateAssistText(text, 4, "head"), /^0123\n… \(truncated 6 chars\)$/);
  assert.match(truncateAssistText(text, 4, "tail"), /^… \(truncated 6 chars\)\n6789$/);
});

test("shell action runs the command through the runner and returns its output", async () => {
  const calls: Array<{ file: string; args: string[] }> = [];
  const out = await runAssistAction(
    { id: "a1", category: "shell", ask: { command: "echo hi" } },
    {
      run: async (file, args) => {
        calls.push({ file, args });
        return capture("hi\n");
      },
    },
  );
  assert.equal(out.ok, true);
  assert.deepEqual(calls, [{ file: "/bin/zsh", args: ["-lc", "echo hi"] }]);
  const result = out.result as Record<string, unknown>;
  assert.equal(result.command, "echo hi");
  assert.equal(result.exit, 0);
  assert.equal(result.stdout, "hi\n");
  assert.equal(result.timedOut, false);
});

test("shell action without a command is an error, never a run", async () => {
  let ran = false;
  const out = await runAssistAction(
    { id: "a2", category: "shell", ask: { note: "nothing" } },
    {
      run: async () => {
        ran = true;
        return capture("");
      },
    },
  );
  assert.equal(ran, false);
  assert.equal(out.ok, false);
  assert.match(out.error ?? "", /no command/);
});

test("logs action runs log show with the window and tails the output", async () => {
  const calls: Array<{ file: string; args: string[] }> = [];
  const out = await runAssistAction(
    { id: "a3", category: "logs", ask: { window: "5m" } },
    {
      run: async (file, args) => {
        calls.push({ file, args });
        return capture("line1\nline2\n");
      },
      maxChars: 10,
    },
  );
  assert.equal(out.ok, true);
  assert.deepEqual(calls, [{ file: "/usr/bin/log", args: ["show", "--last", "5m", "--style", "compact"] }]);
  const result = out.result as Record<string, unknown>;
  assert.equal(result.window, "5m");
  assert.match(String(result.text), /line2/);
});

test("screen-mac asks the wire for a screenshot reading and keeps it small", async () => {
  const out = await runAssistAction(
    { id: "a4", category: "screen-mac", ask: "show the screen" },
    { observe: async (kind) => ({ kind, at: "2026-12-25T12:00:00.000Z", path: "/tmp/shot.png", width: 1280, height: 800 }) },
  );
  assert.equal(out.ok, true);
  assert.deepEqual(out.result, {
    kind: "screenshot",
    at: "2026-12-25T12:00:00.000Z",
    path: "/tmp/shot.png",
    width: 1280,
    height: 800,
  });
  // an oversized reading is trimmed to the named fields
  const big = await runAssistAction(
    { id: "a5", category: "screen", ask: "see" },
    { observe: async () => ({ kind: "screenshot", path: "/tmp/x.png", blob: "x".repeat(200) }), maxChars: 60 },
  );
  assert.equal(big.ok, true);
  assert.equal((big.result as Record<string, unknown>).truncated, true);
  assert.equal((big.result as Record<string, unknown>).blob, undefined);
});

test("an unknown category refuses by name and never throws", async () => {
  const out = await runAssistAction({ id: "a6", category: "teleport", ask: null });
  assert.equal(out.ok, false);
  assert.match(out.error ?? "", /unsupported category: teleport/);
});

test("a throwing runner becomes an error result, not a crash", async () => {
  const out = await runAssistAction(
    { id: "a7", category: "shell", ask: "echo x" },
    {
      run: async () => {
        throw new Error("boom");
      },
    },
  );
  assert.equal(out.ok, false);
  assert.equal(out.error, "boom");
});

test("syncAssistExec runs each approved action once and writes one result file per id", async () => {
  const dataDir = tempData();
  const execPath = join(dataDir, ASSIST_EXEC_FILE);
  writeFileSync(
    execPath,
    JSON.stringify({
      at: "2026-12-25T12:00:00.000Z",
      actions: [
        { id: "abc1234567", category: "shell", ask: "echo one" },
        { id: "def7654321", category: "logs", ask: "1m" },
      ],
    }),
  );
  const seen: string[] = [];
  const opts = {
    run: async (_file: string, args: string[]) => {
      seen.push(args.join(" "));
      return capture("ok\n");
    },
  };
  const ran = await syncAssistExec(dataDir, opts);
  assert.equal(ran, 2);
  assert.equal(seen.length, 2);
  const resultsDir = join(dataDir, ASSIST_RESULTS_DIR);
  const first = JSON.parse(readFileSync(join(resultsDir, "abc1234567.json"), "utf8"));
  assert.equal(first.id, "abc1234567");
  assert.equal(first.ok, true);
  assert.equal(first.result.stdout, "ok\n");
  assert.equal(typeof first.at, "string");

  // a second pass sees the result files and runs NOTHING (a restart never re-runs an action)
  const again = await syncAssistExec(dataDir, opts);
  assert.equal(again, 0);
  assert.equal(seen.length, 2);
});

test("syncAssistExec on a missing or empty exec file is a quiet zero", async () => {
  const dataDir = tempData();
  assert.equal(await syncAssistExec(dataDir), 0);
  writeFileSync(join(dataDir, ASSIST_EXEC_FILE), JSON.stringify({ at: "x", actions: [] }));
  assert.equal(await syncAssistExec(dataDir), 0);
  assert.equal(existsSync(join(dataDir, ASSIST_RESULTS_DIR)), false);
});

test("assistResultFileName keeps a plain file name whatever the id", () => {
  assert.equal(assistResultFileName("abc123"), "abc123.json");
  assert.equal(assistResultFileName("../../etc/passwd"), ".._.._etc_passwd.json");
});

test("spawnCapture runs a real binary and reports its exit code", async () => {
  const out = await spawnCapture("/bin/echo", ["hello"], 5000);
  assert.equal(out.code, 0);
  assert.equal(out.stdout.trim(), "hello");
  assert.equal(out.timedOut, false);
});

test("spawnCapture kills a command at its timeout", async () => {
  const out = await spawnCapture("/bin/sleep", ["5"], 150);
  assert.equal(out.timedOut, true);
});
