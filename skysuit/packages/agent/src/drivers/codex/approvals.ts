/**
 * CODEX APPROVALS.
 *
 * Codex app-server asks permission with a JSON-RPC request (`id` + `method` +
 * `params`). These functions map the three approval requests onto the driver's
 * approval card (`approvalView`), decide what "always" can reach
 * (`approvalReach`) and build the reply (`approvalResponse`).
 */

import type { ApprovalReach, DriverApproval } from "../types.js";

export type Approval = DriverApproval & { kind: string };

export function itemForApproval<T extends { id: string }>(items: readonly T[], params: any = {}): T | undefined {
  const want = typeof params?.itemId === "string" ? params.itemId.trim() : "";
  if (!want) return undefined;
  // Requests carry the bare item ID. The delimiter keeps a partial ID from matching a transcript row.
  return items.find((i) => i.id === want) ?? items.find((i) => i.id.endsWith(`:${want}`));
}

/** Unified diff file headers are metadata and do not count toward the line totals. */
export function fileChangeDetails(text: string, limit = 8): string | undefined {
  let parsed: any;
  try {
    parsed = JSON.parse(text);
  } catch {
    return undefined;
  }
  const changes: any[] = Array.isArray(parsed?.changes) ? parsed.changes : [];
  const lines: string[] = [];
  for (const change of changes) {
    if (typeof change?.path !== "string" || !change.path) continue;
    const kind = typeof change?.kind?.type === "string" ? change.kind.type : "update";
    lines.push(`${kind.padEnd(7)} ${change.path}${diffCounts(change?.diff)}`);
  }
  if (!lines.length) return undefined;
  if (lines.length <= limit) return lines.join("\n");
  return [...lines.slice(0, limit), `… and ${lines.length - limit} more file(s)`].join("\n");
}

function diffCounts(diff: unknown): string {
  if (typeof diff !== "string" || !diff) return "";
  let add = 0;
  let del = 0;
  for (const line of diff.split("\n")) {
    if (line.startsWith("+") && !line.startsWith("+++")) add++;
    else if (line.startsWith("-") && !line.startsWith("---")) del++;
  }
  return add || del ? `  (+${add} −${del})` : "";
}

// File-change requests can carry only an item ID. The referenced transcript row supplies the paths.
export function approvalView(
  method: string,
  params: any = {},
  items: readonly { id: string; text?: string }[] = [],
): Pick<DriverApproval, "command" | "reason" | "cwd" | "details"> {
  const item = itemForApproval(items as readonly { id: string }[], params) as { id: string; text?: string } | undefined;
  return {
    command: params?.command ?? undefined,
    reason: params?.reason ?? undefined,
    cwd: params?.cwd ?? undefined,
    details: params?.permissions
      ? JSON.stringify(params.permissions, null, 2)
      : params?.grantRoot
        ? `Write access: ${params.grantRoot}`
        : method === "item/fileChange/requestApproval" && typeof item?.text === "string"
          ? fileChangeDetails(item.text)
          : undefined,
  };
}

// Only a proposed execution policy amendment can grant approval beyond the session.
export function approvalReach(method: string, params: any = {}): ApprovalReach | null {
  if (method === "item/commandExecution/requestApproval")
    return Array.isArray(params?.proposedExecpolicyAmendment) && params.proposedExecpolicyAmendment.length
      ? "persistent"
      : "session";
  if (method === "item/fileChange/requestApproval") return "session";
  if (method === "item/permissions/requestApproval") return "session";
  return null;
}

export function approvalResponse(
  method: string,
  accept: boolean,
  always: boolean,
  params: any = {},
) {
  if (method === "item/permissions/requestApproval") {
    // Codex uses null for permissions it does not request.
    const permissions = accept
      ? Object.fromEntries(Object.entries(params?.permissions ?? {}).filter(([, v]) => v !== null))
      : {};
    // A denial grants no permissions and keeps the narrower turn scope.
    return { permissions, scope: accept && always ? "session" : "turn" };
  }
  if (!accept) return { decision: "decline" };
  const reach = approvalReach(method, params);
  if (always && reach === "persistent")
    return {
      decision: { acceptWithExecpolicyAmendment: { execpolicy_amendment: params.proposedExecpolicyAmendment } },
    };
  return { decision: always && reach === "session" ? "acceptForSession" : "accept" };
}
