/**
 * THE LINK DOOR — the client side of the suit's network door (`<data>/link-token`
 * + the `/reply` POST a `--device` line goes to).
 *
 * Two facts a client must honour:
 *  1. WHERE the link listens. The door binds ONE interface and the default launch
 *     is `--bind tailscale`: the Mac's tailnet IPv4 only (LAN closed). A client
 *     that assumes `http://127.0.0.1:8790` gets `fetch failed` — the wire CLI's
 *     `say --device` did.
 *  2. ITS PASSWORD. Every route answers 401 without
 *     the door's token (`<data>/link-token`, 0600, `Authorization: Bearer <t>`).
 *
 * So: try loopback, then the tailnet address, probing `GET /state`; send the
 * token from `<data>/link-token` on the `/reply` POST. An explicit `--link` /
 * `SKYSUIT_LINK` is honoured verbatim and never probed.
 */
import { execFileSync } from "node:child_process";
import { existsSync, readFileSync } from "node:fs";
import { join } from "node:path";

export const DEFAULT_LINK_PORT = 8790;
export const LINK_TOKEN_FILENAME = "link-token";

export function linkTokenPath(dataDir: string): string {
  return join(dataDir, LINK_TOKEN_FILENAME);
}

/** The door's token stored in `<data>/link-token` (trimmed), or null when absent/empty. */
export function readLinkToken(dataDir: string | undefined): string | null {
  if (!dataDir) return null;
  const path = linkTokenPath(dataDir);
  if (!existsSync(path)) return null;
  try {
    const token = readFileSync(path, "utf8").trim();
    return token || null;
  } catch {
    return null;
  }
}

/** The Mac's tailnet IPv4 from `tailscale ip -4`, or null when Tailscale is not answering. */
export function tailnetIPv4(): string | null {
  try {
    const out = execFileSync("tailscale", ["ip", "-4"], { encoding: "utf8", timeout: 5000 }).trim();
    const ip = out.split(/\s+/)[0] ?? "";
    return ip || null;
  } catch {
    return null;
  }
}

export interface LinkCandidateOptions {
  /** explicit link base (`--link` / SKYSUIT_LINK) — used verbatim, never probed */
  link?: string;
  /** the link's port (default 8790) */
  port?: number;
  /** the tailnet IPv4 to fall back to (default: `tailscale ip -4`) */
  tailnetIp?: string | null;
}

/** Candidate link bases, in try order: explicit → loopback → tailnet IPv4. */
export function linkCandidates(options: LinkCandidateOptions = {}): string[] {
  const explicit = options.link?.trim();
  if (explicit) return [explicit.replace(/\/+$/, "")];
  const port = options.port ?? DEFAULT_LINK_PORT;
  const out = [`http://127.0.0.1:${port}`];
  const ip = options.tailnetIp === undefined ? tailnetIPv4() : options.tailnetIp;
  if (ip) out.push(`http://${ip}:${port}`);
  return out;
}

export interface ResolveLinkOptions extends LinkCandidateOptions {
  /** the suit's data dir — where `<data>/link-token` lives */
  dataDir?: string;
  /** the door's token (default: read from `<data>/link-token`) */
  token?: string | null;
  /** probe timeout per candidate, ms (default 800) */
  timeoutMs?: number;
}

/**
 * The link base that actually answers: probe each candidate's `GET /state`
 * (with the token) and return the first whose answer is 200 — a 401 still names
 * a door that is THERE (the caller's POST then reports the refusal by status).
 * Falls back to the last candidate so a failure message names a real address.
 */
export async function resolveLinkBase(options: ResolveLinkOptions = {}): Promise<string> {
  if (options.link?.trim()) return options.link.trim().replace(/\/+$/, "");
  const candidates = linkCandidates(options);
  const token = options.token ?? readLinkToken(options.dataDir);
  const timeoutMs = options.timeoutMs ?? 800;
  let reachable: string | null = null;
  for (const base of candidates) {
    try {
      const res = await fetch(`${base}/state`, {
        ...(token ? { headers: { authorization: `Bearer ${token}` } } : {}),
        signal: AbortSignal.timeout(timeoutMs),
      });
      if (res.ok) return base;
      if (!reachable) reachable = base;
    } catch {
      // nothing listening on that address — try the next candidate
    }
  }
  return reachable ?? candidates[candidates.length - 1]!;
}

export interface LinkReplyInput {
  base: string;
  device: string;
  text: string;
  askAt?: string;
  speaker?: string;
  token?: string | null;
  timeoutMs?: number;
}

/** POST an agent line to the link's `/reply` with the door's token; returns the parsed reply. */
export async function postLinkReply(input: LinkReplyInput): Promise<unknown> {
  const headers: Record<string, string> = { "content-type": "application/json" };
  if (input.token) headers.authorization = `Bearer ${input.token}`;
  const res = await fetch(`${input.base}/reply`, {
    method: "POST",
    headers,
    body: JSON.stringify({
      device: input.device,
      text: input.text,
      ...(input.askAt ? { askAt: input.askAt } : {}),
      ...(input.speaker ? { speaker: input.speaker } : {}),
    }),
    signal: AbortSignal.timeout(input.timeoutMs ?? 1500),
  });
  if (!res.ok) {
    throw new Error(`the link refused ${res.status} — ${(await res.text()).slice(0, 200).trim()}`);
  }
  try {
    return await res.json();
  } catch {
    return null;
  }
}
