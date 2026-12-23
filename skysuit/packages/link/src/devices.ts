import { execFileSync } from "node:child_process";
import { hostname, networkInterfaces, type NetworkInterfaceInfo } from "node:os";
import { renameSync, writeFileSync } from "node:fs";
import type { DeviceRegistration, LinkDevice } from "./state.js";

/**
 * THE DEVICE REGISTRY — the two (or more) devices the agent can see.
 *
 * A device is a face the suit is worn on. Today there are two kinds:
 *
 *   host       the Mac the suit runs on (the wire's own machine)
 *   companion  a phone that found the link and keeps its heartbeat going
 *
 * The host row is derived here; companion rows come from the phone's
 * `POST /device` heartbeat and stay online for `ttlMs` since the last one.
 * The registry is written to `<data>/devices.json` so the agent can see both
 * devices with a plain file read, and served over `GET /devices`.
 */

function sysctl(name: string): string | null {
  try {
    return execFileSync("sysctl", ["-n", name], { timeout: 1500 }).toString().trim() || null;
  } catch {
    return null;
  }
}

function swVers(): string | null {
  try {
    return execFileSync("sw_vers", ["-productVersion"], { timeout: 1500 }).toString().trim() || null;
  } catch {
    return null;
  }
}

/** Every IPv4 address a phone on the LAN or the tailnet could reach us on (link-local dropped). */
export function hostAddresses(): string[] {
  const out: string[] = [];
  const interfaces = networkInterfaces();
  for (const list of Object.values(interfaces)) {
    for (const info of (list ?? []) as NetworkInterfaceInfo[]) {
      if (info.family !== "IPv4" || info.internal) continue;
      if (info.address.startsWith("169.254.")) continue;
      out.push(info.address);
    }
  }
  return [...new Set(out)];
}

/** The Mac's own device row. */
export function hostDevice(now: Date = new Date()): LinkDevice {
  const name = hostname().split(".")[0] ?? hostname();
  const version = swVers();
  return {
    id: `mac-${name}`,
    role: "host",
    platform: "macOS",
    name,
    model: sysctl("hw.model") ?? "Mac",
    os: version ? `macOS ${version}` : "macOS",
    online: true,
    lastSeen: now.toISOString(),
    addresses: hostAddresses(),
  };
}

const ID_RE = /^[A-Za-z0-9._-]{1,64}$/;

export interface DeviceRegistryOptions {
  /** host row (default hostDevice()) */
  host?: LinkDevice;
  /** a companion is online while its last heartbeat is younger than this (default 30 s) */
  ttlMs?: number;
  /** where to write the registry the agent reads (`<data>/devices.json`); omit for in-memory only */
  writePath?: string;
}

interface CompanionRow {
  device: Omit<LinkDevice, "online" | "lastSeen">;
  lastSeenMs: number;
}

/** The device registry: host row + companion heartbeats; persists `<data>/devices.json`. */
export class DeviceRegistry {
  private readonly host: LinkDevice;
  private readonly ttlMs: number;
  private readonly writePath: string | null;
  private readonly companions = new Map<string, CompanionRow>();

  constructor(options: DeviceRegistryOptions = {}) {
    this.host = options.host ?? hostDevice();
    this.ttlMs = options.ttlMs ?? 30_000;
    this.writePath = options.writePath ?? null;
  }

  /** A phone heartbeat: upsert one companion row. Returns the device as stored. */
  register(reg: DeviceRegistration, now: Date = new Date()): LinkDevice {
    const raw = typeof reg.id === "string" ? reg.id.trim() : "";
    const id = ID_RE.test(raw) ? raw : `ios-${this.companions.size + 1}`;
    const name = (typeof reg.name === "string" && reg.name.trim()) || id;
    const model = (typeof reg.model === "string" && reg.model.trim()) || "iPhone";
    const version = typeof reg.systemVersion === "string" ? reg.systemVersion.trim() : "";
    const battery = typeof reg.battery === "number" && reg.battery >= 0 && reg.battery <= 1 ? reg.battery : undefined;
    const row: CompanionRow = {
      device: {
        id,
        role: "companion",
        platform: "iOS",
        name,
        model,
        os: version ? `iOS ${version}` : "iOS",
        ...(battery !== undefined ? { battery } : {}),
      },
      lastSeenMs: now.getTime(),
    };
    this.companions.set(id, row);
    this.persist(now);
    return { ...row.device, online: true, lastSeen: now.toISOString() };
  }

  /** The phone says goodbye (app closed / link switched off). */
  remove(id: string, now: Date = new Date()): boolean {
    const gone = this.companions.delete(id);
    if (gone) this.persist(now);
    return gone;
  }

  /** Host first, then companions (online first, then last seen). Expired rows are dropped. */
  devices(now: Date = new Date()): LinkDevice[] {
    const nowMs = now.getTime();
    const host: LinkDevice = {
      ...this.host,
      online: true,
      lastSeen: now.toISOString(),
      addresses: hostAddresses(),
    };
    const companions: LinkDevice[] = [];
    for (const [id, row] of this.companions) {
      const age = nowMs - row.lastSeenMs;
      if (age > this.ttlMs * 10) {
        this.companions.delete(id);
        continue;
      }
      companions.push({
        ...row.device,
        online: age <= this.ttlMs,
        lastSeen: new Date(row.lastSeenMs).toISOString(),
      });
    }
    companions.sort((a, b) => Number(b.online) - Number(a.online) || b.lastSeen.localeCompare(a.lastSeen));
    return [host, ...companions];
  }

  /** Write `<data>/devices.json` (atomic: tmp + rename) for the agent's plain file read. */
  persist(now: Date = new Date()): void {
    if (!this.writePath) return;
    const body = { at: now.toISOString(), devices: this.devices(now) };
    const tmp = `${this.writePath}.tmp-${process.pid}`;
    writeFileSync(tmp, `${JSON.stringify(body, null, 2)}\n`);
    renameSync(tmp, this.writePath);
  }
}
