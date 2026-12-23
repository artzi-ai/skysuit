import { createHash, randomBytes, timingSafeEqual } from "node:crypto";
import { chmodSync, existsSync, mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import type { IncomingHttpHeaders } from "node:http";

/**
 * THE LINK'S PASSWORD — the shared token every request to the network door
 * must carry.
 *
 * One token per suit: generated on first use (24 random bytes, base64url) and
 * written 0600 to `<data>/link-token`; the phone is given it once (the iPhone
 * companion's password field). Every route — /state, /say, /edit, /skin,
 * /mic, /speak … — answers 401 without it.
 */

export const LINK_TOKEN_FILENAME = "link-token";

export function linkTokenPath(dataDir: string): string {
  return join(dataDir, LINK_TOKEN_FILENAME);
}

/** The stored token (trimmed), or null when the file is absent or empty. */
export function readLinkToken(dataDir: string): string | null {
  const path = linkTokenPath(dataDir);
  if (!existsSync(path)) return null;
  try {
    const token = readFileSync(path, "utf8").trim();
    return token || null;
  } catch {
    return null;
  }
}

/** The door's token: the stored one; if none exists, mint one and write it 0600. */
export function ensureLinkToken(dataDir: string): string {
  const existing = readLinkToken(dataDir);
  if (existing) return existing;
  mkdirSync(dataDir, { recursive: true });
  return writeLinkToken(dataDir, freshLinkToken());
}

/** Mint a new token and write it 0600 (the door reads it on next start). */
export function rotateLinkToken(dataDir: string): string {
  mkdirSync(dataDir, { recursive: true });
  return writeLinkToken(dataDir, freshLinkToken());
}

function freshLinkToken(): string {
  return randomBytes(24).toString("base64url");
}

function writeLinkToken(dataDir: string, token: string): string {
  const path = linkTokenPath(dataDir);
  writeFileSync(path, `${token}\n`, { mode: 0o600 });
  try {
    chmodSync(path, 0o600);
  } catch {
    // best effort — the process umask may have narrowed it already
  }
  return token;
}

/** The token a request presents: `Authorization: Bearer <t>` or `X-Skysuit-Token: <t>`. */
export function tokenFromHeaders(headers: IncomingHttpHeaders): string | null {
  const explicit = headers["x-skysuit-token"];
  const first = Array.isArray(explicit) ? explicit[0] : explicit;
  if (typeof first === "string" && first.trim()) return first.trim();
  const auth = headers.authorization;
  if (typeof auth !== "string") return null;
  const match = /^Bearer\s+(.+)$/i.exec(auth.trim());
  const token = match?.[1]?.trim();
  return token || null;
}

/** Constant-time token comparison (sha256 digests — equal length, no early exit). */
export function checkLinkToken(presented: string | null | undefined, expected: string): boolean {
  if (!presented || !expected) return false;
  const a = createHash("sha256").update(presented).digest();
  const b = createHash("sha256").update(expected).digest();
  return timingSafeEqual(a, b);
}
