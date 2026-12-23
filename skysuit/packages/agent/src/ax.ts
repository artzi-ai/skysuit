import type { AxNode } from "@skysuit/contracts";

/**
 * The bounded text outline of an accessibility tree:
 * the model reads roles · titles · values · frames, indented by depth, capped
 * at maxChars so one AX read cannot blow the turn's context budget.
 *
 * ONE definition for both readers of the screen: the loop's `screen.ax` impl
 * (skysuit/packages/host impls.ts) and the MCP bridge (drivers/mcp.ts) — a copy here
 * would be a second definition of the same reading.
 */
export function axOutline(tree: AxNode, maxChars = 6000): { outline: string; lines: number; chars: number; truncated: boolean } {
  const lines: string[] = [];
  let chars = 0;
  let cut = false;
  const push = (line: string): void => {
    if (cut) return;
    if (chars + line.length + 1 > maxChars) {
      cut = true;
      return;
    }
    lines.push(line);
    chars += line.length + 1;
  };
  const walk = (n: AxNode, depth: number): void => {
    if (cut) return;
    const parts: string[] = [n.role];
    if (n.title) parts.push(JSON.stringify(n.title));
    if (n.value) parts.push(`= ${JSON.stringify(n.value)}`);
    if (n.frame) parts.push(`@ ${Math.round(n.frame.x)},${Math.round(n.frame.y)} ${Math.round(n.frame.width)}x${Math.round(n.frame.height)}`);
    push(`${"  ".repeat(depth)}${parts.join(" ")}`);
    for (const child of n.children ?? []) walk(child, depth + 1);
  };
  walk(tree, 0);
  return { outline: lines.join("\n"), lines: lines.length, chars, truncated: cut };
}

/** The structured reading a `screen.ax` tool returns: app · node count · truncation · the bounded outline. */
export function axReading(
  tree: AxNode,
  extra: { app?: unknown; count?: number; truncated?: boolean } = {},
  maxChars = 6000
): { app?: unknown; nodes: number; truncated: boolean; lines: number; chars: number; outline: string } {
  const reading = axOutline(tree, maxChars);
  return {
    ...(extra.app !== undefined ? { app: extra.app } : {}),
    nodes: typeof extra.count === "number" ? extra.count : reading.lines,
    truncated: Boolean(extra.truncated) || reading.truncated,
    lines: reading.lines,
    chars: reading.chars,
    outline: reading.outline,
  };
}
