/**
 * CLAUDE CLI LAUNCH ARGUMENTS — `claudeArgs` / `claudeBinary` /
 * `claudeRuleFor` / `claudeRuleMatches`. The MCP server is the skysuit bridge
 * (`mcp.ts`), and the allowlist is the suit's own built-in tools.
 *
 * A headless `claude -p` turn speaks stream-json on stdin/stdout. The CLI has
 * no TTY, so `--permission-prompts host` + `--permission-prompt-tool` must
 * never be dropped: permissions the allowlist does not cover go to an approval
 * card through the bridge's `approval` tool (never a hung prompt).
 */

import { accessSync, constants, readdirSync, statSync } from "node:fs";
import { homedir } from "node:os";
import { delimiter, join, resolve } from "node:path";
import { CLAUDE_PERMISSION_MODES, type ClaudePermissionMode } from "@skysuit/contracts";
import { createBuiltinTools, selectTools } from "../../tools.js";
import { driverInstructions } from "../types.js";

export { CLAUDE_PERMISSION_MODES };
export type { ClaudePermissionMode };

export const DEFAULT_CLAUDE_PERMISSION_MODE: ClaudePermissionMode = "acceptEdits";

/**
 * The model a claude turn runs on when the config pins none — sonnet, NEVER the
 * CLI's own default (the CLI default is claude-opus-5-5, and Opus is far
 * heavier on the account's plan usage).
 */
export const DEFAULT_CLAUDE_MODEL = "sonnet";

/** The approval tool the CLI invokes for anything outside the allowlist. */
export const CLAUDE_APPROVAL_TOOL = "approval";

/** The MCP server name skysuit hand to both drivers (codex `mcp_servers.skysuit`, claude `mcpServers.skysuit`). */
export const CLAUDE_MCP_SERVER = "skysuit";

/** An unanswered approval expires so the turn can continue with a denial. */
export const CLAUDE_APPROVAL_TIMEOUT_MS = 300_000;

export const CLAUDE_TURN_IDLE_MS = 600_000;

/**
 * The claude MCP tool name for a skysuit tool: the CLI rewrites every
 * character outside [A-Za-z0-9_-] to `_` (`screen.ax` → `screen_ax`), so an
 * allowlist entry built from the tool's own name must apply the same rule.
 */
export function claudeMcpToolName(tool: string, server: string = CLAUDE_MCP_SERVER): string {
  return `mcp__${server}__${tool.replace(/[^A-Za-z0-9_-]/g, "_")}`;
}

/**
 * Built-in claude host tools pre-allowed WITHOUT an approval prompt: the CLI's
 * own dedicated READ operations only. Never a `Bash(<program>:*)` wildcard:
 * those match the whole command string, so a "read-only" program still carries
 * its side-effecting modes (`find -exec`, `find -delete`, `jq -f`, redirections
 * like `cat x > y`, `;`/`&&` chaining). Every shell call now goes through the
 * approval card (`--permission-prompt-tool`) — a fresh approval, per command.
 */
export const CLAUDE_READONLY_BUILTINS = ["Read", "Glob", "Grep"] as const;

/**
 * Shell syntax in a Bash command — chaining, pipelines, redirection, command
 * substitution, newlines. A command carrying any of these is never covered by
 * a standing rule: it needs a fresh approval every time (a program-name prefix
 * means something else once a pipe or a redirect is appended).
 */
export function bashHasShellSyntax(command: string): boolean {
  return /[;&|<>`\n\r]|\$\(|\$\{/.test(command);
}

// Subcommand-specific rules let a user approve git status without also approving git push.
const SUBCOMMAND_PROGRAMS = new Set(["git", "npm", "yarn", "pnpm", "node", "python", "python3", "cargo", "go", "docker", "gh"]);

/**
 * A standing rule for an "always allow" approval, or null when no safe standing
 * rule exists (the call asks for fresh approval next time). Standing rules omit
 * arguments so they also cover subsequent calls with different paths or flags —
 * but only for a BARE program name in a command with NO shell syntax: `;`, a
 * pipe, a redirect or `$(…)` would make the same prefix mean something else.
 */
export function claudeRuleFor(tool: string, input?: unknown): string | null {
  const command = (input as { command?: unknown } | undefined)?.command;
  if (tool === "Bash" && typeof command === "string" && command.trim()) {
    const cmd = command.trim();
    if (bashHasShellSyntax(cmd)) return null;
    const [program, sub] = cmd.split(/\s+/);
    // the program is a bare command name — never a path, flag, quote or expansion
    if (!program || !/^[A-Za-z0-9][A-Za-z0-9._+-]*$/.test(program)) return null;
    if (sub && !sub.startsWith("-") && SUBCOMMAND_PROGRAMS.has(program) && /^[a-z][a-z-]*$/.test(sub))
      return `Bash(${program} ${sub}:*)`;
    return `Bash(${program}:*)`;
  }
  return tool;
}

export function claudeRuleMatches(rule: string, tool: string, input?: unknown): boolean {
  const starred = /^Bash\((.+):\*\)$/.exec(rule);
  const prefix = starred?.[1] ?? /^Bash\((.+)\)$/.exec(rule)?.[1];
  if (prefix === undefined) return rule === tool;
  const command = (input as { command?: unknown } | undefined)?.command;
  if (tool !== "Bash" || typeof command !== "string") return false;
  const cmd = command.trim();
  // a command with shell syntax is never covered by a standing rule — fresh approval
  if (bashHasShellSyntax(cmd)) return false;
  return cmd === prefix || cmd.startsWith(`${prefix} `);
}

export interface ClaudeArgsConfig {
  model?: string;
  permissionMode?: ClaudePermissionMode;
  allowDanger?: boolean;
  /** the CLI's own host tools (default true); false ⇒ `--tools ""` — only the skysuit MCP tools */
  hostTools?: boolean;
  /** config.tools.enabled — the suit-tool FAMILIES pre-allowed on the MCP bridge (omitted ⇒ all) */
  enabledFamilies?: string[];
}

export function claudePermissionMode(config: Pick<ClaudeArgsConfig, "permissionMode" | "allowDanger">): ClaudePermissionMode {
  const mode = config.permissionMode ?? DEFAULT_CLAUDE_PERMISSION_MODE;
  if (!CLAUDE_PERMISSION_MODES.includes(mode)) throw Error("Unknown Claude permission mode");
  if (mode === "bypassPermissions" && config.allowDanger !== true)
    throw Error("Claude bypassPermissions requires allowDanger: true in the agent configuration");
  return mode;
}

export function claudeInstructions(instructions: string): string {
  return driverInstructions(instructions);
}

/**
 * The skysuit tools the claude agent may call without a prompt: every built-in
 * tool (the suit's own screen · pointer · keyboard · overlay · voice · memory)
 * plus the approval gate itself (else asking for approval would prompt for
 * approval recursively).
 */
export function claudeAllowedTools(server: string = CLAUDE_MCP_SERVER, enabledFamilies?: string[]): string[] {
  const all = createBuiltinTools({});
  const builtins = (enabledFamilies ? selectTools(all, enabledFamilies) : all).map((tool) => tool.name);
  return [...builtins, CLAUDE_APPROVAL_TOOL].map((tool) => claudeMcpToolName(tool, server));
}

export interface ClaudeArgsInput {
  config: ClaudeArgsConfig;
  /** the session uuid: --session-id on a new session, --resume on a saved one */
  session: string;
  resume: boolean;
  /** the --mcp-config file the driver wrote (the skysuit bridge entry) */
  mcpFile: string;
  instructions: string;
  /** MCP server name (default skysuit) */
  server?: string;
}

export function claudeArgs(input: ClaudeArgsInput): string[] {
  const server = input.server ?? CLAUDE_MCP_SERVER;
  // hostTools: false hands the CLI NO built-in tools (--tools "" — measured on 2.1.332:
  // the init event's tools array is empty): the agent can only act through the skysuit
  // MCP bridge (screen · pointer · keyboard · overlay · voice · memory), never the host shell.
  const hostTools = input.config.hostTools !== false;
  return [
    "-p",
    "--input-format", "stream-json",
    "--output-format", "stream-json",
    "--verbose",
    input.resume ? "--resume" : "--session-id", input.session,
    "--permission-mode", claudePermissionMode(input.config),
    "--permission-prompts", "host",
    // The host prompt tool routes interactive requests to the session's approval cards.
    "--permission-prompt-tool", claudeMcpToolName(CLAUDE_APPROVAL_TOOL, server),
    "--strict-mcp-config",
    "--mcp-config", input.mcpFile,
    "--allowedTools", ...claudeAllowedTools(server, input.config.enabledFamilies), ...(hostTools ? CLAUDE_READONLY_BUILTINS : []),
    ...(hostTools ? [] : ["--tools", ""]),
    "--append-system-prompt", claudeInstructions(input.instructions),
    "--model", input.config.model ?? DEFAULT_CLAUDE_MODEL,
  ];
}

/** Resolve the `claude` executable: option → CLAUDE_BIN → PATH → nvm → homebrew → repo node_modules. */
export function claudeBinary(option?: string): string {
  const nvm = join(homedir(), ".nvm/versions/node");
  let versions: string[] = [];
  try {
    versions = readdirSync(nvm)
      .filter((v) => /^v\d+\.\d+\.\d+$/.test(v))
      .sort((a, b) => b.localeCompare(a, "en", { numeric: true }))
      .slice(0, 32);
  } catch {
    /* nvm is optional */
  }
  const candidates = [
    option,
    process.env.CLAUDE_BIN,
    ...(process.env.PATH ?? "").split(delimiter).filter(Boolean).map((dir) => join(dir, "claude")),
    ...versions.map((v) => join(nvm, v, "bin/claude")),
    "/opt/homebrew/bin/claude",
    "/usr/local/bin/claude",
    resolve(import.meta.dirname, "../../../../../../node_modules/.bin/claude"),
  ].filter((path): path is string => !!path);
  for (const path of candidates) {
    try {
      accessSync(path, constants.X_OK);
      if (statSync(path).isFile()) return resolve(path);
    } catch {
      /* A missing or inaccessible candidate does not end the search. */
    }
  }
  throw Error(
    `Claude Code executable not found. Checked option, CLAUDE_BIN, PATH, ${nvm}/v*/bin/claude and: ${[...new Set(candidates)].join(", ")}`,
  );
}
