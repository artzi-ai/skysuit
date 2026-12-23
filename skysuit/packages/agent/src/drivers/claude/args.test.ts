// Claude CLI launch arguments + standing permission rules.
import test from "node:test";
import assert from "node:assert/strict";
import {
  CLAUDE_APPROVAL_TOOL,
  CLAUDE_PERMISSION_MODES,
  CLAUDE_READONLY_BUILTINS,
  DEFAULT_CLAUDE_MODEL,
  DEFAULT_CLAUDE_PERMISSION_MODE,
  bashHasShellSyntax,
  claudeAllowedTools,
  claudeArgs,
  claudeBinary,
  claudeMcpToolName,
  claudePermissionMode,
  claudeRuleFor,
  claudeRuleMatches,
} from "./args.js";
import { createBuiltinTools } from "../../tools.js";

const args = (config: Parameters<typeof claudeArgs>[0]["config"] = {}, resume = false) =>
  claudeArgs({ config, session: "session", resume, mcpFile: "mcp.json", instructions: "Office instructions" });

test("claude opens a persistent stream in headless acceptEdits mode with the approval gate routed to the suit bridge", () => {
  assert.deepEqual(args(), [
    "-p",
    "--input-format", "stream-json",
    "--output-format", "stream-json",
    "--verbose",
    "--session-id", "session",
    "--permission-mode", "acceptEdits",
    // Host prompts route calls that need permission to an approval card.
    "--permission-prompts", "host",
    "--permission-prompt-tool", "mcp__skysuit__approval",
    "--strict-mcp-config",
    "--mcp-config", "mcp.json",
    "--allowedTools",
    ...createBuiltinTools({}).map((tool) => `mcp__skysuit__${tool.name.replace(/[^A-Za-z0-9_-]/g, "_")}`),
    "mcp__skysuit__approval",
    ...CLAUDE_READONLY_BUILTINS,
    "--append-system-prompt",
    "You are the built-in agent of Skysuit on this Mac. Use the skysuit tools for the screen, pointer, keyboard, drawing and speech — they are the suit's own capabilities. Report only what a tool actually returned; never claim an observation or an action you did not take.\nOffice instructions",
    "--model", DEFAULT_CLAUDE_MODEL,
  ]);
});

test("an unset model runs on sonnet, never the CLI's own default", () => {
  assert.equal(DEFAULT_CLAUDE_MODEL, "sonnet");
  const flags = args();
  assert.equal(flags[flags.indexOf("--model") + 1], "sonnet");
  const pinned = args({ model: "opus" });
  assert.equal(pinned[pinned.indexOf("--model") + 1], "opus", "an explicit config still wins");
});

test("every suit tool is allowlisted under the CLI's MCP naming, and the approval gate asks for no approval of its own", () => {
  const flags = args();
  const allowed = flags.slice(flags.indexOf("--allowedTools") + 1, flags.indexOf("--append-system-prompt"));
  // The CLI rewrites dots to underscores in MCP tool names (measured on 2.1.332).
  assert.ok(allowed.includes("mcp__skysuit__screen_ax"));
  assert.ok(allowed.includes("mcp__skysuit__keyboard_typeText"));
  assert.ok(allowed.includes("mcp__skysuit__overlay_draw"));
  assert.ok(allowed.includes("mcp__skysuit__memory_note"));
  assert.ok(allowed.includes("mcp__skysuit__agent_handoff"));
  assert.equal(claudeMcpToolName(CLAUDE_APPROVAL_TOOL), "mcp__skysuit__approval");
  assert.ok(allowed.includes(claudeMcpToolName(CLAUDE_APPROVAL_TOOL)));
  assert.ok(!allowed.includes("mcp__skysuit__screen.ax"), "the unsanitized name is never sent");
  assert.deepEqual(
    allowed,
    [
      ...createBuiltinTools({}).map((tool) => claudeMcpToolName(tool.name)),
      claudeMcpToolName(CLAUDE_APPROVAL_TOOL),
      ...CLAUDE_READONLY_BUILTINS,
    ],
    "nothing beyond the built-in tools + the approval gate + read-only builtins is pre-allowed",
  );
});

test("hostTools: false starts the CLI with --tools \"\" and drops the read-only host builtins (suit tools only)", () => {
  const flags = args({ permissionMode: "bypassPermissions", allowDanger: true, hostTools: false });
  assert.equal(flags[flags.indexOf("--tools") + 1], "", "no built-in host tool is offered");
  const allowed = flags.slice(flags.indexOf("--allowedTools") + 1, flags.indexOf("--tools"));
  for (const rule of CLAUDE_READONLY_BUILTINS) assert.ok(!allowed.includes(rule), `host rule ${rule} is not pre-allowed`);
  assert.ok(allowed.includes("mcp__skysuit__screen_ax"), "the suit's own tools stay allowed");
  assert.ok(allowed.includes(claudeMcpToolName(CLAUDE_APPROVAL_TOOL)));
  // The default (and hostTools: true) keeps the built-in host tools and adds no --tools flag.
  for (const config of [{}, { hostTools: true }]) {
    const kept = args(config);
    assert.ok(!kept.includes("--tools"));
    assert.ok(kept.includes(CLAUDE_READONLY_BUILTINS[0]!));
  }
});

test("the permission mode is passed through; bypass needs allowDanger: true", () => {
  for (const mode of CLAUDE_PERMISSION_MODES) {
    if (mode === "bypassPermissions") continue;
    const flags = args({ permissionMode: mode });
    assert.equal(flags[flags.indexOf("--permission-mode") + 1], mode);
  }
  assert.equal(args()[args().indexOf("--permission-mode") + 1], DEFAULT_CLAUDE_PERMISSION_MODE);
  for (const allowDanger of [undefined, false])
    assert.throws(() => claudePermissionMode({ permissionMode: "bypassPermissions", allowDanger }), /allowDanger: true/);
  assert.equal(claudePermissionMode({ permissionMode: "bypassPermissions", allowDanger: true }), "bypassPermissions");
  const bypass = args({ permissionMode: "bypassPermissions", allowDanger: true });
  assert.equal(bypass[bypass.indexOf("--permission-mode") + 1], "bypassPermissions");
});

test("a saved session resumes with the selected model and no --session-id", () => {
  const flags = args({ model: "sonnet" }, true);
  assert.equal(flags[flags.indexOf("--resume") + 1], "session");
  assert.ok(!flags.includes("--session-id"));
  assert.deepEqual(flags.slice(-2), ["--model", "sonnet"]);
});

test("a rule is the program (or its subcommand), never the whole command line", () => {
  assert.equal(claudeRuleFor("Bash", { command: "git push origin main" }), "Bash(git push:*)");
  assert.equal(claudeRuleFor("Bash", { command: "ls -la" }), "Bash(ls:*)");
  assert.equal(claudeRuleFor("Bash", { command: "npm run build" }), "Bash(npm run:*)");
  assert.equal(claudeRuleFor("mcp__skysuit__skin", {}), "mcp__skysuit__skin");
  assert.ok(claudeRuleMatches("Bash(ls:*)", "Bash", { command: "ls -la" }));
  assert.ok(!claudeRuleMatches("Bash(ls:*)", "Bash", { command: "lsof -i" }));
  assert.ok(claudeRuleMatches("Bash(ls:*)", "Bash", { command: "ls" }));
  assert.ok(claudeRuleMatches("Bash(git push:*)", "Bash", { command: "git push origin x" }));
  assert.ok(!claudeRuleMatches("Bash(git push:*)", "Bash", { command: "git pushx" }));
  assert.ok(!claudeRuleMatches("Bash(ls:*)", "Bash", {}));
  assert.ok(claudeRuleMatches("mcp__skysuit__skin", "mcp__skysuit__skin", {}));
  assert.ok(!claudeRuleMatches("mcp__skysuit__skin", "mcp__skysuit__memory_note", {}));
});

test("no standing rule for a command with shell syntax — pipes, redirects, chaining, substitution need fresh approval", () => {
  assert.equal(bashHasShellSyntax("ls -la"), false);
  for (const command of [
    "cat /etc/hosts > /tmp/out",
    "ls | grep secret",
    "ls; rm -rf ~/tmp",
    "ls && curl https://example.com",
    "echo $(whoami)",
    "echo `id`",
    "ls\nrm -rf /",
    "jq -f prog.jq data.json > out",
  ]) {
    assert.equal(bashHasShellSyntax(command), true, command);
    assert.equal(claudeRuleFor("Bash", { command }), null, `no standing rule for: ${command}`);
    for (const rule of ["Bash(cat:*)", "Bash(ls:*)", "Bash(jq:*)", "Bash(git:*)"]) {
      assert.equal(claudeRuleMatches(rule, "Bash", { command }), false, `${rule} must not cover: ${command}`);
    }
  }
  // a path or flag as the program name never becomes a standing rule either
  assert.equal(claudeRuleFor("Bash", { command: "/tmp/evil.sh" }), null);
  assert.equal(claudeRuleFor("Bash", { command: "./run.sh --x" }), null);
  // a bash command with shell syntax still requires approval even if a rule names its program
  assert.equal(claudeRuleMatches("Bash(cat:*)", "Bash", { command: "cat a.txt" }), true);
});

test("the pre-allowed host builtins are dedicated read operations only — no Bash wildcard", () => {
  assert.deepEqual([...CLAUDE_READONLY_BUILTINS], ["Read", "Glob", "Grep"]);
  const flags = args();
  const allowed = flags.slice(flags.indexOf("--allowedTools") + 1, flags.indexOf("--append-system-prompt"));
  assert.ok(!allowed.some((rule) => rule.startsWith("Bash(")), "no Bash command is pre-allowed");
});

test("config.tools.enabled narrows the pre-allowed suit tools (and the bridge's own tools)", () => {
  const allowed = claudeAllowedTools("skysuit", ["see"]);
  assert.ok(allowed.includes("mcp__skysuit__screen_screenshot"));
  assert.ok(!allowed.includes("mcp__skysuit__pointer_click"), "act is not pre-allowed when disabled");
  assert.ok(allowed.includes("mcp__skysuit__approval"));
  const flags = args({ enabledFamilies: ["remember"] });
  const list = flags.slice(flags.indexOf("--allowedTools") + 1, flags.indexOf("--append-system-prompt"));
  assert.ok(list.includes("mcp__skysuit__memory_note"));
  assert.ok(!list.includes("mcp__skysuit__screen_screenshot"));
});

test("the binary resolver honours an explicit executable path", () => {
  assert.equal(claudeBinary(process.execPath), process.execPath);
  assert.equal(claudeBinary("/nonexistent/claude-nope"), claudeBinary(), "a missing option falls through to the real lookup");
});
