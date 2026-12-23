import { pathToFileURL } from "node:url";
import type { AgentDriverKind } from "@skysuit/contracts";
import { createHost } from "./host.js";

/** The turn engines `--driver` accepts: the built-in loop · pi · codex CLI · claude CLI. */
export const DRIVER_KINDS: readonly AgentDriverKind[] = ["loop", "pi", "codex", "claude"];

const USAGE = `skysuit-turn — one end-to-end turn on this Mac

usage:
  yarn turn "<utterance>" [options]

  loads config/skysuit.config.json (else the local preset), builds the model
  provider, the dated journal + memory, the driver and the built-in tools, and
  runs ONE wake: utterance → context → model → action, journaled.

options:
  --root <dir>      repo root (config/, data/, plugins/) — default: cwd
  --config <file>   config file — default: <root>/config/skysuit.config.json
  --driver <kind>   turn engine for THIS turn: loop | pi | codex | claude
                    (overrides agent.driver in the config; default: the config's)
  --json            print the settle record as JSON
  -h, --help        this text

The turn engine comes from agent.driver in the config (default: the built-in
loop) or --driver for one turn. codex runs one turn through the Codex CLI
app-server on this Mac's ~/.codex/auth.json (a thread id is persisted in
<data>/codex-thread.json). claude runs one turn through the Claude Code CLI on
~/.claude.json (a session id is persisted in <data>/claude-session.json).

The local preset talks to any OpenAI-compatible endpoint (Ollama at
http://127.0.0.1:11434/v1 by default); set model.model in your config file to a
model that endpoint has. Keys come from the environment (OPENROUTER_API_KEY,
GEMINI_API_KEY) — never from the config.

For the built-in loop, SKYSUIT_WIRE_SOCKET=<socket> makes the screen tools use a
Skysuit.app's wire (e.g. an SSH tunnel to a guest VM) instead of the local
driver plugin; SKYSUIT_WIRE_FILE_SCRIPT=<script> reads a guest screenshot path
over "<script> cat <path>" (e.g. guest-ssh.sh). config model.vision: true hands
the model the screenshot png (an image part).`;

export interface CliOptions {
  utterance?: string;
  root?: string;
  configPath?: string;
  driver?: AgentDriverKind;
  json: boolean;
  help: boolean;
}

export function parseArgs(argv: string[]): CliOptions {
  const opts: CliOptions = { json: false, help: false };
  const words: string[] = [];
  for (let i = 0; i < argv.length; i++) {
    const arg = argv[i]!;
    if (arg === "--help" || arg === "-h") opts.help = true;
    else if (arg === "--json") opts.json = true;
    else if (arg === "--root") opts.root = argv[++i];
    else if (arg === "--config") opts.configPath = argv[++i];
    else if (arg === "--driver") {
      const value = argv[++i];
      if (value === undefined) throw new Error(`--driver needs a value (${DRIVER_KINDS.join(" | ")})`);
      if (!(DRIVER_KINDS as readonly string[]).includes(value)) {
        throw new Error(`unknown driver '${value}' — pick one of: ${DRIVER_KINDS.join(", ")}`);
      }
      opts.driver = value as AgentDriverKind;
    } else if (arg.startsWith("--")) throw new Error(`unknown option ${arg} (try --help)`);
    else words.push(arg);
  }
  if (words.length) opts.utterance = words.join(" ");
  return opts;
}

export async function main(argv: string[]): Promise<number> {
  const opts = parseArgs(argv);
  if (opts.help || opts.utterance === undefined) {
    console.log(USAGE);
    return opts.help ? 0 : 2;
  }

  const host = await createHost({
    ...(opts.root !== undefined ? { root: opts.root } : {}),
    ...(opts.configPath !== undefined ? { configPath: opts.configPath } : {}),
    ...(opts.driver !== undefined ? { agentDriver: opts.driver } : {}),
  });

  if ((host.driverKind === "loop" || host.driverKind === "pi") && !host.provider.isConfigured()) {
    console.error(`${host.provider.id}: no API key — set the provider's key in the environment (the config carries no secrets)`);
    return 2;
  }

  let settle;
  try {
    settle = await host.turn(opts.utterance);
  } finally {
    await host.close();
  }

  if (opts.json) {
    console.log(JSON.stringify(settle, null, 2));
    return 0;
  }

  console.log(`root       ${host.root}`);
  console.log(`config     ${host.configSource === "file" ? host.configPath : `preset (${host.config.preset ?? "local"} — no config file)`}`);
  console.log(`agent      ${host.driverKind}`);
  console.log(`model      ${host.provider.id} · ${host.config.model.model}`);
  console.log(`driver     ${host.driver.id}`);
  console.log(`tools      ${host.tools.map((t) => t.name).join(", ") || "(none)"}`);
  console.log(`utterance  ${settle.utterance}`);
  console.log(`reply      ${settle.reply ?? "(no reply)"}`);
  console.log(
    `action     tools ${settle.toolCalls.map((c) => c.name).join(", ") || "(none)"} · annotations ${settle.annotations.length} · stopped ${settle.stopRequested} · ${settle.elapsedMs} ms`,
  );
  console.log(`journal    ${host.journal().length} entries — ${host.state.dir}`);
  return 0;
}

const entry = process.argv[1];
if (entry && import.meta.url === pathToFileURL(entry).href) {
  main(process.argv.slice(2)).then(
    (code) => {
      process.exitCode = code;
    },
    (err: unknown) => {
      console.error(err instanceof Error ? err.message : String(err));
      process.exitCode = 1;
    },
  );
}
