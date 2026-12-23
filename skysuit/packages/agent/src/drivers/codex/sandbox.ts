// SKYSUIT_AGENT_WRITABLE_ROOTS lists additional writable paths using the platform path delimiter.
// Reporting missing roots makes configuration errors visible when a sandboxed write fails.

import { existsSync } from "node:fs";
import { delimiter, resolve } from "node:path";

export type CodexSandboxConfig = {
  sandbox_workspace_write?: { writable_roots?: string[]; network_access?: boolean };
};

// Network access lets the agent reach a local endpoint without escalation. It also
// permits connections to any other host reachable from the sandbox host.
export function sandboxNetwork(env: Record<string, string | undefined> = process.env): boolean {
  return String(env.SKYSUIT_AGENT_SANDBOX_NETWORK ?? "").trim() !== "0";
}

export function parseWritableRoots(
  raw: string | undefined,
  exists: (p: string) => boolean = existsSync,
): { roots: string[]; dropped: string[] } {
  const entries = String(raw ?? "")
    .split(delimiter)
    .map((s) => s.trim())
    .filter(Boolean);
  const roots: string[] = [];
  const dropped: string[] = [];
  for (const entry of entries) {
    const abs = resolve(entry);
    if (exists(abs)) {
      if (!roots.includes(abs)) roots.push(abs);
    } else {
      dropped.push(abs);
    }
  }
  return { roots, dropped };
}

export function codexSandboxConfig(
  env: Record<string, string | undefined> = process.env,
  exists: (p: string) => boolean = existsSync,
  warn: (msg: string) => void = (msg) => console.warn(msg),
): CodexSandboxConfig {
  const { roots, dropped } = parseWritableRoots(env.SKYSUIT_AGENT_WRITABLE_ROOTS, exists);
  for (const d of dropped) warn(`[skysuit] SKYSUIT_AGENT_WRITABLE_ROOTS: ignoring missing path ${d}`);
  // Network access is independent of extra writable roots. Omitting the setting leaves the Codex default in effect.
  const network = sandboxNetwork(env);
  if (roots.length === 0) return network ? { sandbox_workspace_write: { network_access: true } } : {};
  return { sandbox_workspace_write: { writable_roots: roots, ...(network ? { network_access: true } : {}) } };
}
