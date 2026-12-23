#!/usr/bin/env node
/**
 * skysuit-link — the suit's network door for the iPhone companion.
 *
 *   yarn link                      serve the link (127.0.0.1:8790 — loopback): GET /state · /devices · POST /device · /gone
 *   yarn link state [--json]       print the suit's state once — what the phone would see
 *   yarn link devices [--json]     print the device registry once (the Mac host + known phones)
 *   yarn link token [--json] [--rotate]  print the door's password (or mint a new one; restart to apply)
 *
 * Options: --root <dir> (the skysuit root; default cwd) · --data <dir> · --socket <path>
 *          --port <n> (default 8790) · --bind <addr|tailscale> (default 127.0.0.1, loopback) · --ttl-ms <n> (default 30000)
 *
 * The door is PASSWORD-PROTECTED: every request must
 * carry the token (`Authorization: Bearer <token>`) stored in `<data>/link-token`
 * (0600, minted on first start). `yarn door token` prints it for the phone's
 * password field. `--bind tailscale` binds the Mac's tailnet IPv4 only (LAN closed,
 * encrypted by the tailnet).
 *
 * PLAIN-HTTP BINDING RULE: the door speaks plain HTTP, so the bearer token would
 * cross any non-loopback network in clear text. The default is loopback; a LAN
 * bind (`0.0.0.0`, a LAN IP) is REFUSED unless `--allow-lan-http` is passed
 * explicitly (a trusted LAN), and `--bind tailscale` is the encrypted way to
 * pair the phone.
 */
import { execFileSync } from "node:child_process";
import { existsSync } from "node:fs";
import { resolve } from "node:path";
import { CONFIG_FILENAME, loadConfig } from "@skysuit/config";
import { wireSocketPath } from "@skysuit/wire";
import { DeviceRegistry, hostDevice } from "./devices.js";
import { createLinkServer, DEFAULT_PORT, wireStateFrom } from "./server.js";
import { DEFAULT_LENS_FOCUS, composeLinkState, readActiveSkin, readSuitFiles } from "./state.js";
import { ensureLinkToken, linkTokenPath, rotateLinkToken } from "./token.js";

/** Loopback only: the machine itself can reach the door, the network cannot. */
export function isLoopbackBind(bind: string): boolean {
  return bind === "localhost" || bind === "::1" || bind === "[::1]" || bind.startsWith("127.");
}

/** `--bind tailscale` → the Mac's tailnet IPv4 (`tailscale ip -4`), so the LAN address stays closed. */
function resolveBind(bind: string): string {
  if (bind !== "tailscale") return bind;
  let out = "";
  try {
    out = execFileSync("tailscale", ["ip", "-4"], { encoding: "utf8", timeout: 5000 }).trim();
  } catch (err) {
    throw new Error(`could not read the tailnet address from tailscale ip -4: ${err instanceof Error ? err.message : String(err)}`);
  }
  const ip = out.split(/\s+/)[0] ?? "";
  if (!ip) throw new Error("tailscale ip -4 printed no address — is Tailscale running on this Mac?");
  return ip;
}

function parseArgs(argv: string[]): { verb: string; flags: Record<string, string | boolean> } {
  const flags: Record<string, string | boolean> = {};
  const rest: string[] = [];
  for (let i = 0; i < argv.length; i++) {
    const arg = argv[i]!;
    if (arg.startsWith("--")) {
      const key = arg.slice(2);
      const next = argv[i + 1];
      if (next !== undefined && !next.startsWith("--")) {
        flags[key] = next;
        i++;
      } else flags[key] = true;
    } else rest.push(arg);
  }
  return { verb: rest[0] ?? "serve", flags };
}

function dataDirOf(root: string, flags: Record<string, string | boolean>): string {
  if (typeof flags.data === "string") return resolve(flags.data);
  const loaded = loadConfig(resolve(root, "config", CONFIG_FILENAME));
  const data = loaded.config.directories.data;
  return data.startsWith("/") ? data : resolve(root, data);
}

async function main(): Promise<void> {
  const { verb, flags } = parseArgs(process.argv.slice(2));
  const root = resolve(typeof flags.root === "string" ? flags.root : process.cwd());
  const dataDir = dataDirOf(root, flags);
  const socketPath = typeof flags.socket === "string" ? resolve(flags.socket) : wireSocketPath(root);
  const ttlMs = typeof flags["ttl-ms"] === "string" ? Number(flags["ttl-ms"]) : 30_000;

  if (verb === "state") {
    const now = new Date();
    const wire = await wireStateFrom(socketPath);
    const files = readSuitFiles(dataDir, wire);
    const registry = new DeviceRegistry({ ttlMs, writePath: `${dataDir}/devices.json`, host: hostDevice(now) });
    const skin = readActiveSkin(root, dataDir);
    const state = composeLinkState({ at: now, files, host: hostDevice(now), devices: registry.devices(now), skin });
    if (flags.json) {
      console.log(JSON.stringify(state, null, 2));
      return;
    }
    console.log(`skysuit link state @ ${state.at} · ${state.version || "wire silent"}`);
    console.log(`  suit    ${state.suit.state}${state.suit.muted ? " (muted)" : ""} · agent ${state.suit.agentName} · seat ${state.suit.seat ?? "—"}`);
    if (state.suit.lastLine) console.log(`  agent   ${state.suit.lastLine.speaker ?? "?"}: ${state.suit.lastLine.text.slice(0, 140)}`);
    if (state.suit.liveLine) console.log(`  room    ${state.suit.liveLine.speaker ?? "?"}: ${state.suit.liveLine.text.slice(0, 140)}`);
    console.log(`  working ${state.working.count} — ${state.working.items.map((w) => `${w.code} ${w.detail}`).join(" · ") || "—"}`);
    console.log(`  devices ${state.devices.map((d) => `${d.role}:${d.name}${d.online ? "" : " (offline)"}`).join(" · ")}`);
    console.log(`  skin    ${state.skin ? `${state.skin.name} (${state.skin.id}) · accent ${state.skin.accent} · background ${state.skin.background}` : "—"}`);
    console.log(`  level   ${state.level.toFixed(2)}${state.level === 0 ? " (silent or stale)" : ""}`);
    console.log(`  focus   ${state.focus.toFixed(2)}${state.focus === DEFAULT_LENS_FOCUS ? " (default)" : ""}`);
    return;
  }

  if (verb === "devices") {
    const now = new Date();
    const registry = new DeviceRegistry({ ttlMs, writePath: `${dataDir}/devices.json`, host: hostDevice(now) });
    const devices = registry.devices(now);
    if (flags.json) {
      console.log(JSON.stringify({ at: now.toISOString(), devices }, null, 2));
      return;
    }
    for (const d of devices) {
      console.log(`${d.role.padEnd(9)} ${d.name} · ${d.model} · ${d.os} · ${d.online ? "online" : `offline (${d.lastSeen})`}${d.addresses ? ` · ${d.addresses.join(" ")}` : ""}`);
    }
    return;
  }

  if (verb === "token") {
    const token = flags.rotate ? rotateLinkToken(dataDir) : ensureLinkToken(dataDir);
    if (flags.json) {
      console.log(JSON.stringify({ path: linkTokenPath(dataDir), token, ...(flags.rotate ? { rotated: true } : {}) }, null, 2));
      return;
    }
    console.log(token);
    if (flags.rotate) console.error(`skysuit link: new password written to ${linkTokenPath(dataDir)} — restart the door (and update the phone) to use it`);
    return;
  }

  if (verb !== "serve") {
    console.error(`unknown verb: ${verb} (use: serve | state | devices | token)`);
    process.exitCode = 2;
    return;
  }

  if (!existsSync(dataDir)) {
    console.error(`skysuit link: data dir not found: ${dataDir}`);
    process.exitCode = 1;
    return;
  }

  const registry = new DeviceRegistry({ ttlMs, writePath: `${dataDir}/devices.json`, host: hostDevice() });
  const port = typeof flags.port === "string" ? Number(flags.port) : DEFAULT_PORT;
  const rawBind = typeof flags.bind === "string" ? flags.bind : "127.0.0.1";
  const bind = resolveBind(rawBind);
  // plain HTTP + a non-loopback listener puts the bearer token on the wire in clear
  // text: refuse unless the caller asked for it (tailscale = encrypted transport, or
  // an explicit --allow-lan-http on a trusted LAN)
  if (rawBind !== "tailscale" && !isLoopbackBind(bind) && flags["allow-lan-http"] !== true) {
    console.error(
      `skysuit link: refusing to listen on ${bind} over plain HTTP — the bearer token would cross the network in clear text. ` +
        `Use --bind tailscale (encrypted tailnet, the phone pairing path), keep the default --bind 127.0.0.1 (loopback), ` +
        `or pass --allow-lan-http to accept plain HTTP on a trusted LAN.`,
    );
    process.exitCode = 2;
    return;
  }
  const token =
    typeof flags.token === "string" && flags.token.trim()
      ? flags.token.trim()
      : process.env.SKYSUIT_LINK_TOKEN?.trim() || ensureLinkToken(dataDir);
  const link = await createLinkServer({ dataDir, root, socketPath, port, bind, registry, token });

  registry.persist();
  const host = registry.devices()[0]!;
  console.log(`skysuit link — ${host.model} (${host.os}) · ${host.addresses?.join(" · ") ?? "no address"}`);
  console.log(`  listening on http://${bind}:${link.port}  (state: /state · devices: /devices)`);
  console.log(`  password: protected — every request needs Authorization: Bearer <token> (${linkTokenPath(dataDir)}; \`yarn door token\` prints it)`);
  console.log(`  devices file: ${dataDir}/devices.json`);
  console.log(`  socket: ${socketPath}`);
  if (bind === "0.0.0.0" || bind === "::") console.log("  note: bound to all interfaces over plain HTTP (--allow-lan-http) — pass --bind tailscale to keep the LAN closed and the transport encrypted");

  const beat = setInterval(() => registry.persist(), 5_000);
  const shutdown = () => {
    clearInterval(beat);
    registry.persist();
    void link.close().then(() => process.exit(0));
  };
  process.on("SIGINT", shutdown);
  process.on("SIGTERM", shutdown);
}

await main();
