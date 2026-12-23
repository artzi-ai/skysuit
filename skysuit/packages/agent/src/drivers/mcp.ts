/**
 * THE SKYSUIT MCP BRIDGE — a stdio MCP
 * server (hand-rolled JSON-RPC 2.0: initialize · notifications/initialized ·
 * tools/list · tools/call · ping) that exposes the suit's built-in tool
 * families over the wire, so a provider CLI driver (codex, claude) can use
 * the same screen · pointer · keyboard · overlay · voice · memory tools the
 * loop has:
 *
 *   screen.screenshot  → wire observe {kind:"screenshot"}
 *   screen.ax          → wire observe {kind:"ax"} (+ the bounded outline)
 *   window.list        → wire observe {kind:"windows"}
 *   window.place/tile  → wire act {kind:"place", id, x, y, w, h}
 *   pointer.click/drag → wire act {kind:"click"|"drag"}
 *   keyboard.key/type  → wire act {kind:"key"|"type"}
 *   overlay.draw       → wire draw {…}
 *   voice.speak        → wire say {text}
 *   memory.note        → the local AgentState memory file (no wire)
 *   agent.handoff      → the local AgentState journal (no wire)
 *
 * THE ONE-SEAT TRAP (PLAN §6): the wire's `hello` / `bye` are the seat
 * (Wire.swift) — the bridge NEVER calls them, so a driver child can never
 * displace the built-in agent. The tools ride `observe` / `act` / `draw` /
 * `say`, which do not test the seat.
 *
 * The tool definitions are NOT restated here: the JSON schemas come from
 * `createBuiltinTools()` itself (one definition for the loop and the bridge).
 *
 * Spawned by a driver as `node dist/drivers/mcp.js --root <root> --state-dir <dir>`
 * (see `skysuitMcpServer()`); the host builds that entry for codex's
 * `mcp_servers.skysuit`.
 */

import { execFileSync } from "node:child_process";
import { readFileSync } from "node:fs";
import { createConnection } from "node:net";
import { createInterface } from "node:readline";
import { resolve } from "node:path";
import { fileURLToPath } from "node:url";
import type {
  AgentConfig,
  AgentTool,
  AgentToolContext,
  Annotation,
  AxNode,
  Rect,
  WindowInfo,
  WindowPlacement,
} from "@skysuit/contracts";
import { WireClient } from "@skysuit/wire";
import { axReading } from "../ax.js";
import { systemClock } from "../clock.js";
import { scaleScreenshot, screenshotScaleNote, type ScreenshotShrinker } from "../image-shrink.js";
import { AgentState } from "../state.js";
import { createBuiltinTools, selectTools, type FeedbackResult, type SkinsResult, type ToolImpls } from "../tools.js";

export const MCP_SERVER_INFO = { name: "skysuit", version: "0.0.1" } as const;

/**
 * A screenshot reading (`{kind:"screenshot", out: <png path>, width, height, …}`)
 * as an MCP image content block — the pixels ride the tool result itself, so a
 * CLI driver (claude · codex) sees the screen without a second model round trip
 * spent on a Read of the file. Returns null for anything else (or an unreadable
 * png), and the caller falls back to the text reading alone.
 */
export function screenshotImagePart(
  out: unknown,
  readFile: (path: string) => Buffer = readFileSync,
): { type: "image"; data: string; mimeType: string } | null {
  return screenshotImageContent(out, readFile)?.image ?? null;
}

/**
 * A screenshot reading as an MCP image block, downscaled to `maxWidth` when
 * the screen is wider (`model.screenshotMaxWidth`, H083 L2): a 2240×1260 png
 * costs vision tokens on every round trip. When the png was shrunk the note
 * tells the model the screen is still full size — it multiplies image pixel
 * coordinates by `scale` (the loop's own note, one wording). `note` is null
 * when nothing was scaled.
 */
export function screenshotImageContent(
  out: unknown,
  readFile: (path: string) => Buffer = readFileSync,
  options: { maxWidth?: number; shrink?: ScreenshotShrinker } = {},
): { image: { type: "image"; data: string; mimeType: string }; note: string | null } | null {
  const shot = out as { kind?: unknown; out?: unknown; width?: unknown; height?: unknown } | null | undefined;
  if (!shot || shot.kind !== "screenshot" || typeof shot.out !== "string" || !shot.out) return null;
  let png: Buffer;
  try {
    png = readFile(shot.out);
  } catch {
    return null;
  }
  const width = typeof shot.width === "number" ? shot.width : 0;
  const height = typeof shot.height === "number" ? shot.height : 0;
  const scaled = scaleScreenshot(png, width, options.maxWidth, options.shrink);
  if (!scaled) {
    return { image: { type: "image", data: png.toString("base64"), mimeType: "image/png" }, note: null };
  }
  return {
    image: { type: "image", data: scaled.png.toString("base64"), mimeType: "image/png" },
    note: screenshotScaleNote("screen.screenshot", {
      width,
      height,
      imageWidth: scaled.width,
      imageHeight: scaled.height,
      scale: scaled.scale,
    }),
  };
}

/** The MCP protocol revisions this bridge speaks, newest first. */
export const MCP_PROTOCOL_VERSIONS = ["2025-06-18", "2025-03-26", "2024-11-05"] as const;

export const DEFAULT_MCP_PROTOCOL_VERSION = "2025-06-18";

/**
 * The wire methods that touch the ONE SEAT (Wire.swift). The bridge must
 * never call them: a driver's tool call would displace the built-in agent.
 */
export const WIRE_SEAT_METHODS = ["hello", "bye"] as const;

/** The slice of WireClient the bridge needs (tests pass a fake). */
export interface WireCaller {
  request<T = unknown>(method: string, params?: Record<string, unknown>): Promise<T>;
  close?(): void;
}

/**
 * The built-in tool implementations backed by the wire (see the file header).
 * `state` supplies the local memory file + journal for `remember` / `handoff`.
 */
export function wireToolImpls(call: WireCaller, state?: AgentState): ToolImpls {
  const r = <T = unknown>(method: string, params: Record<string, unknown> = {}): Promise<T> => call.request<T>(method, params);
  return {
    screenshot: (displayId) =>
      r("observe", { kind: "screenshot", ...(displayId !== undefined ? { displayId } : {}) }),
    windows: async () => {
      const result = await r<Record<string, unknown>>("observe", { kind: "windows" });
      return {
        visible: (result.visible as Rect | undefined) ?? { x: 0, y: 0, width: 0, height: 0 },
        ...(typeof result.frontmost === "string" ? { frontmost: result.frontmost } : {}),
        windows: Array.isArray(result.windows) ? (result.windows as WindowInfo[]) : [],
      };
    },
    placeWindow: async (id, rect) =>
      (await r<WindowPlacement>("act", {
        kind: "place",
        id,
        x: rect.x,
        y: rect.y,
        w: rect.width,
        h: rect.height,
      })) as WindowPlacement,
    accessibilityTree: async (options) => {
      const result = await r<Record<string, unknown>>("observe", {
        kind: "ax",
        limit: options?.limit ?? 120,
        depth: options?.depth ?? 8,
      });
      const tree = (result.tree ?? { role: "?" }) as AxNode;
      return axReading(tree, {
        ...(result.app !== undefined ? { app: result.app } : {}),
        ...(typeof result.count === "number" ? { count: result.count } : {}),
        ...(typeof result.truncated === "boolean" ? { truncated: result.truncated } : {}),
      });
    },
    click: async (point, button) => {
      await r("act", { kind: "click", x: point.x, y: point.y, ...(button ? { button } : {}) });
    },
    drag: async (from, to, options) => {
      await r("act", {
        kind: "drag",
        x1: from.x,
        y1: from.y,
        x2: to.x,
        y2: to.y,
        ...(options?.steps !== undefined ? { steps: options.steps } : {}),
        ...(options?.durationMs !== undefined ? { durationMs: options.durationMs } : {}),
        ...(options?.button ? { button: options.button } : {}),
      });
    },
    key: async (combo) => {
      await r("act", { kind: "key", combo });
    },
    typeText: async (text) => {
      await r("act", { kind: "type", text });
    },
    draw: async (spec) => (await r("draw", spec as unknown as Record<string, unknown>)) as Annotation,
    speak: async (text) => {
      await r("say", { text });
    },
    remember: (note) => {
      if (!state) throw new Error("memory.note: the bridge has no state dir (start it with --state-dir)");
      return state.appendMemory(note);
    },
    handoff: async (to, message) => {
      if (!state) throw new Error("agent.handoff: the bridge has no state dir (start it with --state-dir)");
      state.append({ kind: "handoff", to, message });
    },
    feedback: async (input) =>
      (await r<FeedbackResult>("feedback", { ...input })) as FeedbackResult,
    skins: async (input) => (await r<SkinsResult>("skins", { ...input })) as SkinsResult,
  };
}

export interface McpBridgeOptions {
  /** repo root: resolves `<data>/wire.sock` from config when no socketPath is given */
  root: string;
  /** explicit wire socket path (overrides the root's config resolution) */
  socketPath?: string;
  /** the host's AgentState dir (memory.md · session.jsonl) for remember / handoff */
  stateDir?: string;
  memoryCapChars?: number;
  /**
   * The claude driver's approval door (a Unix socket the ClaudeDriver listens
   * on). Present only for the claude driver: `tools/list` then also carries the
   * CLI's permission-prompt tool (`approval`), which is NOT a built-in tool and
   * is answered by the driver's approval card. Codex never passes it, so its
   * tools/list stays exactly createBuiltinTools().
   */
  approvalSocket?: string;
  /** a wire caller override (tests) */
  wire?: WireCaller;
  /** read a screenshot file whose path is on ANOTHER machine's disk (the guest wire over SSH):
   *  the default is readFileSync; a remote reader e.g. `execFileSync(sshScript, ["cat", path])` */
  readFile?: (path: string) => Buffer;
  /** shrink the screenshot image to this max width (px) before base64 — the bridge counterpart of
   *  the loop's `model.screenshotMaxWidth`; the model gets a MULTIPLY-by-`scale` note beside it */
  imageMaxWidth?: number;
  /** the shrinker seam (tests) — defaults to the macOS `sips` shrink */
  shrink?: ScreenshotShrinker;
  /**
   * `config.tools.enabled` — the tool FAMILIES the operator enabled. The bridge
   * serves only those tools: anything outside is neither declared in tools/list
   * nor dispatchable via tools/call (a disabled family can never reach the wire
   * through the MCP path). Omitted ⇒ every built-in tool (library default; the
   * host always passes config.tools.enabled).
   */
  enabledFamilies?: string[];
  now?: () => Date;
}

export interface McpBridge {
  tools: AgentTool[];
  /** Handle one JSON-RPC message; returns the reply object, or null for a notification. */
  handle(message: unknown): Promise<Record<string, unknown> | null>;
  close(): void;
}

export function createSkysuitMcp(options: McpBridgeOptions): McpBridge {
  const call: WireCaller =
    options.wire ??
    new WireClient({
      root: options.root,
      ...(options.socketPath ? { socketPath: options.socketPath } : {}),
    });
  const state = options.stateDir
    ? new AgentState({
        dir: options.stateDir,
        clock: systemClock,
        memoryCapChars: options.memoryCapChars ?? 4000,
      })
    : undefined;
  const allTools = createBuiltinTools(wireToolImpls(call, state));
  const tools = options.enabledFamilies ? selectTools(allTools, options.enabledFamilies) : allTools;
  const byName = new Map(tools.map((t) => [t.name, t]));
  const disabled = new Set(allTools.map((t) => t.name).filter((n) => !byName.has(n)));
  const config: AgentConfig = {
    name: "skysuit",
    skin: "default",
    limits: { maxTurnsPerWake: 1, contextBudgetChars: 0 },
    memory: { capChars: options.memoryCapChars ?? 4000 },
  };
  const now = options.now ?? (() => new Date());
  const ctx = (): AgentToolContext => ({ config, now: now().toISOString(), record: () => {} });
  const approvalSocket = options.approvalSocket;
  const mcpTools: Array<{ name: string; description: string; inputSchema: unknown }> = tools.map((t) => ({
    name: t.name,
    description: t.description,
    inputSchema: t.parameters,
  }));
  if (approvalSocket) mcpTools.push(APPROVAL_TOOL_DECLARATION);

  async function handle(raw: unknown): Promise<Record<string, unknown> | null> {
    const msg = (raw ?? {}) as Record<string, unknown>;
    if (msg.id === undefined || msg.id === null) return null; // a notification — never answered
    const id = msg.id;
    const method = typeof msg.method === "string" ? msg.method : "";
    const params = (msg.params && typeof msg.params === "object" ? msg.params : {}) as Record<string, unknown>;
    const ok = (result: unknown) => ({ jsonrpc: "2.0", id, result });
    const fail = (code: number, message: string) => ({ jsonrpc: "2.0", id, error: { code, message } });
    try {
      switch (method) {
        case "initialize": {
          const asked = typeof params.protocolVersion === "string" ? params.protocolVersion : "";
          const protocolVersion = (MCP_PROTOCOL_VERSIONS as readonly string[]).includes(asked)
            ? asked
            : DEFAULT_MCP_PROTOCOL_VERSION;
          return ok({ protocolVersion, capabilities: { tools: {} }, serverInfo: MCP_SERVER_INFO });
        }
        case "ping":
          return ok({});
        case "tools/list":
          return ok({ tools: mcpTools });
        case "tools/call": {
          const name = typeof params.name === "string" ? params.name : "";
          if (name === APPROVAL_TOOL_NAME && approvalSocket) {
            const args = (params.arguments && typeof params.arguments === "object" ? params.arguments : {}) as Record<string, unknown>;
            try {
              const decision = await askApprovalDoor(approvalSocket, args);
              return ok({ content: [{ type: "text", text: decision }] });
            } catch (err) {
              // An unreachable door is a DENY: the CLI applies its own {behavior} contract.
              return ok({
                content: [
                  {
                    type: "text",
                    text: JSON.stringify({
                      behavior: "deny",
                      message: `The Skysuit approval door is unreachable (${err instanceof Error ? err.message : String(err)}), so the call was refused.`,
                    }),
                  },
                ],
              });
            }
          }
          const tool = byName.get(name);
          if (!tool) {
            const why = disabled.has(name)
              ? `tool '${name}' is disabled — config.tools.enabled is [${(options.enabledFamilies ?? []).join(", ")}]`
              : `unknown tool '${name}' — tools: ${tools.map((t) => t.name).join(", ")}`;
            return ok({
              content: [{ type: "text", text: `skysuit: ${why}` }],
              isError: true,
            });
          }
          const args = (params.arguments && typeof params.arguments === "object" ? params.arguments : {}) as Record<
            string,
            unknown
          >;
          try {
            const out = await tool.run(args, ctx());
            const text = typeof out === "string" ? out : JSON.stringify(out ?? null, null, 2);
            const shot = screenshotImageContent(out, options.readFile, {
              ...(options.imageMaxWidth !== undefined ? { maxWidth: options.imageMaxWidth } : {}),
              ...(options.shrink ? { shrink: options.shrink } : {}),
            });
            const content: Array<Record<string, unknown>> = [{ type: "text", text }];
            if (shot) {
              content.push(shot.image);
              if (shot.note) content.push({ type: "text", text: shot.note });
            }
            return ok({ content });
          } catch (err) {
            return ok({
              content: [{ type: "text", text: err instanceof Error ? err.message : String(err) }],
              isError: true,
            });
          }
        }
        default:
          return fail(-32601, `skysuit MCP bridge: method not found: ${method}`);
      }
    } catch (err) {
      return fail(-32603, err instanceof Error ? err.message : String(err));
    }
  }

  return {
    tools,
    handle,
    close: () => call.close?.(),
  };
}

/** The claude CLI's permission-prompt tool name (not a built-in suit tool). */
export const APPROVAL_TOOL_NAME = "approval";

/** The MCP declaration of the claude permission gate (only listed when the driver passed an approval socket). */
export const APPROVAL_TOOL_DECLARATION = {
  name: APPROVAL_TOOL_NAME,
  description:
    "Permission gate for the Claude CLI (not a tool you call). It asks the user, through Skysuit's approval card, whether a tool call may run, and returns the decision in the CLI's own {behavior} contract.",
  inputSchema: {
    type: "object",
    properties: {
      tool_name: { type: "string" },
      input: {},
      tool_use_id: { type: "string" },
    },
    required: ["tool_name"],
  },
} as const;

/**
 * Ask the driver's approval door (a Unix socket): one JSON line each way. The
 * door answers with the CLI's own decision contract ({behavior:"allow",
 * updatedInput} | {behavior:"deny", message}); we hand that text back verbatim.
 */
export function askApprovalDoor(socketPath: string, args: Record<string, unknown>): Promise<string> {
  return new Promise((resolvePromise, reject) => {
    const conn = createConnection(socketPath);
    let buf = "";
    const timer = setTimeout(() => {
      conn.destroy();
      reject(new Error("approval door did not answer within 310 s"));
    }, 310_000);
    conn.setEncoding("utf8");
    conn.on("data", (chunk) => {
      buf += chunk;
      const nl = buf.indexOf("\n");
      if (nl < 0) return;
      clearTimeout(timer);
      conn.end();
      resolvePromise(buf.slice(0, nl));
    });
    conn.on("error", (err) => {
      clearTimeout(timer);
      reject(err);
    });
    conn.write(`${JSON.stringify({ tool: args.tool_name, input: args.input, tool_use_id: args.tool_use_id })}\n`);
  });
}

export interface McpStreams {
  input: NodeJS.ReadableStream;
  output: NodeJS.WritableStream;
}

/**
 * Serve the bridge over newline-delimited JSON-RPC (the MCP stdio transport):
 * one message per line, one reply line per request, none for a notification.
 * Messages are handled in order; stdin EOF ends the loop.
 */
export async function serveMcp(
  bridge: McpBridge,
  streams: McpStreams = { input: process.stdin, output: process.stdout }
): Promise<void> {
  const rl = createInterface({ input: streams.input, crlfDelay: Infinity });
  const write = (value: unknown) => streams.output.write(`${JSON.stringify(value)}\n`);
  let queue: Promise<void> = Promise.resolve();
  rl.on("line", (line) => {
    const text = line.trim();
    if (!text) return;
    queue = queue
      .then(async () => {
        let message: unknown;
        try {
          message = JSON.parse(text);
        } catch {
          write({ jsonrpc: "2.0", id: null, error: { code: -32700, message: "parse error" } });
          return;
        }
        const reply = await bridge.handle(message);
        if (reply !== null) write(reply);
      })
      .catch((err) => {
        write({ jsonrpc: "2.0", id: null, error: { code: -32603, message: err instanceof Error ? err.message : String(err) } });
      });
  });
  await new Promise<void>((resolvePromise) => rl.once("close", () => resolvePromise()));
  await queue;
}

/**
 * The codex `tools` map: the ENABLED built-in tools auto-approved (codex's own
 * command approvals stay live). A family config.tools.enabled leaves out gets no
 * approval entry — it is not served at all.
 */
export function skysuitMcpToolApprovals(enabledFamilies?: string[]): Record<string, { approval_mode: "approve" }> {
  const approvals: Record<string, { approval_mode: "approve" }> = {};
  const all = createBuiltinTools({});
  const tools = enabledFamilies ? selectTools(all, enabledFamilies) : all;
  for (const tool of tools) approvals[tool.name] = { approval_mode: "approve" };
  return approvals;
}

/** The `mcp_servers.skysuit` entry a driver passes to codex (or claude's --mcp-config). */
export interface McpServerEntry {
  command: string;
  args: string[];
  tools: Record<string, { approval_mode: "approve" }>;
}

/**
 * The command that starts this bridge as the driver's child: the built
 * `dist/drivers/mcp.js` under plain node, or the TS source under tsx when the
 * caller runs from source (dev/tests).
 */
export function skysuitMcpServer(options: {
  root: string;
  stateDir: string;
  memoryCapChars?: number;
  /** explicit wire socket — the bridge talks to ANOTHER suit's wire (e.g. the guest VM's
   *  Skysuit.app over an SSH-forwarded socket, so the agent's vision is the guest screen
   *  only); falls back to SKYSUIT_WIRE_SOCKET, else <root>/<data>/wire.sock */
  socketPath?: string;
  /** a host script that reads a REMOTE file (`<script> cat <path>` → stdout): when the wire
   *  lives on another machine its screenshot `out` path is on that machine's disk.
   *  Falls back to SKYSUIT_WIRE_FILE_SCRIPT. */
  fileScript?: string;
  /** shrink the bridge's screenshot images to this max width (px) before base64 (`model.screenshotMaxWidth`) */
  imageMaxWidth?: number;
  /** config.tools.enabled — the tool families the bridge serves; passed as `--tools <csv>` */
  enabledFamilies?: string[];
}): McpServerEntry {
  const here = fileURLToPath(import.meta.url);
  const args = here.endsWith(".ts") ? [fileURLToPath(import.meta.resolve("tsx/cli")), here] : [here];
  args.push("--root", options.root, "--state-dir", options.stateDir);
  if (options.memoryCapChars !== undefined) args.push("--memory-cap", String(options.memoryCapChars));
  const socketPath = options.socketPath ?? process.env.SKYSUIT_WIRE_SOCKET;
  if (socketPath) args.push("--socket", socketPath);
  const fileScript = options.fileScript ?? process.env.SKYSUIT_WIRE_FILE_SCRIPT;
  if (fileScript) args.push("--file-script", fileScript);
  if (options.imageMaxWidth !== undefined) args.push("--image-max-width", String(options.imageMaxWidth));
  if (options.enabledFamilies !== undefined) args.push("--tools", options.enabledFamilies.join(","));
  return { command: process.execPath, args, tools: skysuitMcpToolApprovals(options.enabledFamilies) };
}

interface CliOptions {
  root?: string;
  socket?: string;
  stateDir?: string;
  memoryCap?: number;
  approvalSocket?: string;
  fileScript?: string;
  imageMaxWidth?: number;
  enabledFamilies?: string[];
}

function parseCli(argv: string[]): CliOptions {
  const out: CliOptions = {};
  for (let i = 0; i < argv.length; i++) {
    const arg = argv[i];
    if (arg === "--root") out.root = argv[++i];
    else if (arg === "--socket") out.socket = argv[++i];
    else if (arg === "--state-dir") out.stateDir = argv[++i];
    else if (arg === "--approval-socket") out.approvalSocket = argv[++i];
    else if (arg === "--file-script") out.fileScript = argv[++i];
    else if (arg === "--memory-cap") {
      const value = Number(argv[++i]);
      if (Number.isFinite(value) && value > 0) out.memoryCap = value;
    }
    else if (arg === "--image-max-width") {
      const value = Number(argv[++i]);
      if (Number.isFinite(value) && value > 0) out.imageMaxWidth = value;
    }
    else if (arg === "--tools") {
      out.enabledFamilies = String(argv[++i] ?? "").split(",").map((s) => s.trim()).filter(Boolean);
    }
  }
  return out;
}

async function main(): Promise<void> {
  const args = parseCli(process.argv.slice(2));
  const fileScript = args.fileScript ? resolve(args.fileScript) : undefined;
  const bridge = createSkysuitMcp({
    root: resolve(args.root ?? process.cwd()),
    ...(args.socket ? { socketPath: resolve(args.socket) } : {}),
    ...(args.stateDir ? { stateDir: resolve(args.stateDir) } : {}),
    ...(args.memoryCap !== undefined ? { memoryCapChars: args.memoryCap } : {}),
    ...(args.approvalSocket ? { approvalSocket: resolve(args.approvalSocket) } : {}),
    ...(args.imageMaxWidth !== undefined ? { imageMaxWidth: args.imageMaxWidth } : {}),
    ...(args.enabledFamilies !== undefined ? { enabledFamilies: args.enabledFamilies } : {}),
    ...(fileScript
      ? {
          readFile: (p: string) => execFileSync(fileScript, ["cat", p], { maxBuffer: 128 * 1024 * 1024 }),
        }
      : {}),
  });
  const shutdown = () => {
    bridge.close();
    process.exit(0);
  };
  process.on("SIGTERM", shutdown);
  process.on("SIGINT", shutdown);
  await serveMcp(bridge);
  bridge.close();
}

const invokedDirectly = process.argv[1] !== undefined && resolve(process.argv[1]) === fileURLToPath(import.meta.url);
if (invokedDirectly) {
  main().catch((err) => {
    process.stderr.write(`skysuit mcp bridge: ${err instanceof Error ? err.message : String(err)}\n`);
    process.exit(1);
  });
}
