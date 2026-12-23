#!/usr/bin/env node
/**
 * skysuit-wire — the thin CLI on top of the suit's local socket (a
 * unix-domain socket + a thin `skysuit` CLI on top, so an external agent can
 * wear the suit).
 *
 *   yarn wire state
 *   yarn wire hello --name "my agent"
 *   yarn wire ledger [--since ISO] [--limit N]
 *   yarn wire say "on it"
 *   yarn wire draw '{"kind":"rect","rect":{"x":10,"y":10,"width":200,"height":80}}'
 *   yarn wire observe --kind screenshot        (displays | screenshot | ax)
 *   yarn wire mark --at <at> --source <sourceId> [--act|--acknowledged] [--by <name>] [--reason "…"]
 *   yarn wire watch [--once]                  (context OUT: the ring, then events)
 *   yarn wire bye
 *   yarn wire call <method> '<json-params>'
 *
 * Global flags: --root <dir> (config + data), --socket <path>, --json (raw output),
 *               --link <url> (the link door for --device; default: auto — 127.0.0.1:8790,
 *               else the tailnet IPv4 from `tailscale ip -4`, with <data>/link-token).
 */
import { parseArgs } from "node:util";
import { WireClient } from "./client.js";
import { postLinkReply, readLinkToken, resolveLinkBase } from "./link-door.js";
import type { WireDrawInput, WireEvent } from "./protocol.js";

const USAGE = `skysuit-wire — the thin CLI for the suit's local JSON socket (<data>/wire.sock)

usage: yarn wire <verb> [args] [--root <dir>] [--socket <path>] [--json]

verbs:
  state                              who holds the seat + version + data dir
  hello --name <name>                take the ONE seat
  bye [--name <name>]                give the seat back
  ledger [--since ISO] [--limit N]   the transcript ring the bubble reads
  say [--text-only] [--ask ISO]… [--device <id>] <words…>
                                     speak on screen (queued, one line at a time);
                                     --text-only pulls the row up WITHOUT saying it aloud;
                                     --ask <ISO> stamps the ask instant so the row shows
                                     the turn time (ask -> reply); repeat --ask for each
                                     original message that caused the reply;
                                     --device <id> addresses the reply to that device (the
                                     iOS companion that asked): the line goes to the link's
                                     POST /reply (the phone shows + speaks it) and the Mac
                                     row is TEXT ONLY (not spoken there)
  react --emoji <e> [--ask ISO] [--id <messageId>]
                                     a reaction instead of a spoken line: the avatar
                                     plays the emoji on the wearer's message row
  relate --from <id|ISO> --to <id|ISO> [--note "…"]
                                     mark a connection between a message and an
                                     earlier one it relates to (from = the newer
                                     message); the chat panel links the two rows
  stop                               cut the line being said now — its receipt records
                                     the word the karaoke reached
  receipts [--id <id>] [--limit N]   the speech receipts: complete, or cut at word N with
                                     the words said and the words NOT said
  draw '<annotation json>'           append an annotation to the drawings feed
  focus --x <0..1> --y <0..1> [--w N] [--note "…"]
                                     a focus point for the agent-view heat map
                                     (normalised, top-left origin)
  observe [--kind displays|screenshot|ax] [--limit N] [--depth N] [--display ID]
  mark --at <at> --source <src> [--act|--acknowledged] [--by <name>] [--reason "…"]
                                     the agent's dated mark on an utterance
                                     (--acknowledged: taken into account, not
                                     acted on — the row reads ACKNOWLEDGED)
  watch [--once]                     context OUT: the ring, then one event per change
  call <method> '<json params>'      any wire method
  ping                               liveness
`;

/** One readable speech receipt: what was said / what was NOT said. */
function receiptLine(r: {
  id: string;
  at: string;
  state: string;
  text: string;
  word?: number;
  spokenText?: string;
  unspokenText?: string;
  reason?: string;
}): string {
  if (r.state === "cut") {
    const at = r.word !== undefined ? ` at word ${r.word}` : " (word unknown)";
    const why = r.reason ? ` (${r.reason})` : "";
    return `[CUT] #${r.id} ${r.at}${why}${at} — said: "${r.spokenText ?? "?"}" · NOT said: "${r.unspokenText ?? "?"}"`;
  }
  return `[OK ] #${r.id} ${r.at} — ${r.text}`;
}

async function main(argv: string[]): Promise<number> {
  const { values, positionals } = parseArgs({
    args: argv,
    allowPositionals: true,
    options: {
      root: { type: "string" },
      socket: { type: "string" },
      json: { type: "boolean", default: false },
      name: { type: "string" },
      since: { type: "string" },
      limit: { type: "string" },
      act: { type: "boolean", default: false },
      acknowledged: { type: "boolean", default: false },
      at: { type: "string" },
      source: { type: "string" },
      by: { type: "string" },
      reason: { type: "string" },
      kind: { type: "string" },
      x: { type: "string" },
      y: { type: "string" },
      w: { type: "string" },
      note: { type: "string" },
      depth: { type: "string" },
      display: { type: "string" },
      once: { type: "boolean", default: false },
      "text-only": { type: "boolean", default: false },
      emoji: { type: "string" },
      ask: { type: "string", multiple: true },
      id: { type: "string" },
      from: { type: "string" },
      to: { type: "string" },
      device: { type: "string" },
      link: { type: "string" },
      help: { type: "boolean", short: "h", default: false },
    },
  });

  const verb = positionals[0];
  if (!verb || values.help) {
    console.log(USAGE);
    return values.help ? 0 : 2;
  }

  const client = new WireClient({
    ...(values.root !== undefined ? { root: values.root } : {}),
    ...(values.socket !== undefined ? { socketPath: values.socket } : {}),
  });
  try {
    switch (verb) {
      case "ping": {
        const r = await client.ping();
        console.log(values.json ? JSON.stringify(r) : `pong ${r.at}`);
        return 0;
      }
      case "state": {
        const r = await client.state();
        if (values.json) console.log(JSON.stringify(r, null, 2));
        else console.log(`seat ${r.seat ?? "(free)"} · ${r.version} · ${r.dataDir}`);
        return 0;
      }
      case "hello": {
        const name = values.name ?? positionals.slice(1).join(" ");
        if (!name) throw new Error("hello needs a name: --name <name>");
        const r = await client.hello(name);
        if (values.json) console.log(JSON.stringify(r, null, 2));
        else console.log(`seat ${r.seat} · ${r.version}`);
        return 0;
      }
      case "bye": {
        const r = await client.bye(values.name);
        console.log(values.json ? JSON.stringify(r) : "seat free");
        return 0;
      }
      case "ledger": {
        const r = await client.ledger({
          ...(values.since !== undefined ? { since: values.since } : {}),
          ...(values.limit !== undefined ? { limit: Number(values.limit) } : {}),
        });
        if (values.json) console.log(JSON.stringify(r, null, 2));
        else {
          for (const e of r.entries) {
            const mark = e.mark ? (e.mark.act ? "[ACT]" : "[had]") : e.interim ? "[ ~ ]" : "[   ]";
            console.log(`${mark} ${e.at} ${e.sourceId} — ${e.text}`);
          }
          console.log(`${r.count} entry(ies)`);
        }
        return 0;
      }
      case "say": {
        const text = positionals.slice(1).join(" ");
        if (!text) throw new Error("say needs words: yarn wire say [--text-only] [--device <id>] <text>");
        const device = values.device?.trim();
        // --device: the reply is FOR that device (the iOS duplex) — the
        // Mac row is TEXT ONLY (the phone is the mouth), then the same line is
        // POSTed to the link's /reply so that device shows (and speaks) it.
        const textOnly = values["text-only"] === true || Boolean(device);
        const asks = values.ask ?? [];
        const r = await client.say(text, {
          ...(textOnly ? { speak: false } : {}),
          ...(asks.length ? { askAts: asks } : {}),
        });
        if (device) {
          // THE LINK DOOR: it listens on the tailnet IP when `--bind tailscale`
          // (not 127.0.0.1) and answers 401 without its token (<data>/link-token).
          const dataDir = (await client.state()).dataDir;
          const token = process.env.SKYSUIT_LINK_TOKEN?.trim() || readLinkToken(dataDir);
          const base = await resolveLinkBase({ ...(values.link !== undefined ? { link: values.link } : {}), dataDir, ...(token ? { token } : {}) });
          let link: unknown;
          try {
            link = await postLinkReply({
              base,
              device,
              text,
              ...(asks.length ? { askAt: asks[0] } : {}),
              ...(typeof r.agent === "string" ? { speaker: r.agent } : {}),
              ...(token ? { token } : {}),
            });
          } catch (err) {
            throw new Error(`say --device ${device}: ${err instanceof Error ? err.message : String(err)}`);
          }
          if (!values.json) console.log(`said to ${device} (Mac text-only): ${r.said}`);
          else console.log(JSON.stringify({ ...r, device, link }, null, 2));
          return 0;
        }
        if (values.json) console.log(JSON.stringify(r, null, 2));
        else if (textOnly) console.log(`text only (not spoken): ${r.said}`);
        else console.log(`said: ${r.said}${r.queued ? ` (queued ${r.queued} behind)` : ""}`);
        return 0;
      }
      case "react": {
        const emoji = values.emoji ?? positionals[1];
        if (!emoji) throw new Error("react needs --emoji <e> (e.g. yarn wire react --emoji 👍 --ask <ISO>)");
        const r = await client.react({
          emoji,
          ...(values.ask?.length ? { askAt: values.ask[0] } : values.at !== undefined ? { askAt: values.at } : {}),
          ...(values.id !== undefined ? { messageId: values.id } : {}),
        });
        if (values.json) console.log(JSON.stringify(r, null, 2));
        else console.log(`reacted ${r.reacted} on ${r.messageId ?? r.askAt}`);
        return 0;
      }
      case "relate": {
        const from = values.from ?? positionals[1];
        const to = values.to ?? positionals[2];
        if (!from || !to) {
          throw new Error(
            "relate needs --from <messageId|ISO> --to <messageId|ISO> (from = the newer message)",
          );
        }
        const r = await client.relate({
          from,
          to,
          ...(values.note !== undefined ? { note: values.note } : {}),
        });
        if (values.json) console.log(JSON.stringify(r, null, 2));
        else console.log(`related #${r.from} ↔ #${r.to}${r.note ? ` — ${r.note}` : ""}`);
        return 0;
      }
      case "stop": {
        const r = await client.stop();
        if (values.json) console.log(JSON.stringify(r, null, 2));
        else console.log(`stopped #${r.id}: ${r.text}`);
        return 0;
      }
      case "receipts": {
        const r = await client.receipts({
          ...(values.id !== undefined ? { id: values.id } : {}),
          ...(values.limit !== undefined ? { limit: Number(values.limit) } : {}),
        });
        if (values.json) console.log(JSON.stringify(r, null, 2));
        else {
          for (const x of r.receipts) console.log(receiptLine(x));
          console.log(`${r.count} receipt(s)`);
        }
        return 0;
      }
      case "draw": {
        const raw = positionals.slice(1).join(" ");
        if (!raw) throw new Error("draw needs an annotation JSON");
        const annotation = JSON.parse(raw) as WireDrawInput;
        const r = await client.draw(annotation);
        if (values.json) console.log(JSON.stringify(r, null, 2));
        else console.log(`drew ${r.kind} ${r.id} at ${r.at}`);
        return 0;
      }
      case "observe": {
        const r = await client.observe({
          kind: values.kind ?? "displays",
          ...(values.limit !== undefined ? { limit: Number(values.limit) } : {}),
          ...(values.depth !== undefined ? { depth: Number(values.depth) } : {}),
          ...(values.display !== undefined ? { displayId: values.display } : {}),
        });
        console.log(JSON.stringify(r, null, 2));
        return 0;
      }
      case "focus": {
        if (values.x === undefined || values.y === undefined) {
          throw new Error("focus needs --x <0..1> --y <0..1>");
        }
        const r = (await client.request("focus", {
          x: Number(values.x),
          y: Number(values.y),
          ...(values.w !== undefined ? { w: Number(values.w) } : {}),
          ...(values.note !== undefined ? { note: values.note } : {}),
        })) as {
          recorded: { at: string; x: number; y: number; w: number; note: string | null };
          count: number;
        };
        if (values.json) console.log(JSON.stringify(r, null, 2));
        else {
          console.log(
            `focus ${r.recorded.x.toFixed(3)},${r.recorded.y.toFixed(3)} w=${r.recorded.w} — ${r.count} point(s)`,
          );
        }
        return 0;
      }
      case "mark": {
        if (!values.at || !values.source) {
          throw new Error("mark needs --at <at> --source <sourceId>");
        }
        const r = await client.markHandled({
          at: values.at,
          sourceId: values.source,
          act: values.act,
          ...(values.acknowledged ? { acknowledged: true } : {}),
          ...(values.by !== undefined ? { by: values.by } : {}),
          ...(values.reason !== undefined ? { reason: values.reason } : {}),
        });
        if (values.json) console.log(JSON.stringify(r, null, 2));
        else
          console.log(
            `marked ${r.at}|${r.sourceId} act=${r.mark.act}${r.mark.acknowledged ? " acknowledged" : ""} by=${r.mark.by}`,
          );
        return 0;
      }
      case "watch": {
        const r = await client.watch((ev: WireEvent) => {
          console.log(JSON.stringify(ev));
        });
        if (values.json) console.log(JSON.stringify(r, null, 2));
        else {
          for (const e of r.entries) console.log(`[ ${e.at} ${e.sourceId} ] ${e.text}`);
          console.log(`watching (${r.count} in the ring) — one JSON line per event`);
        }
        if (values.once) {
          client.close();
          return 0;
        }
        // stay subscribed until killed
        await new Promise<void>(() => {});
        return 0;
      }
      case "call": {
        const method = positionals[1];
        if (!method) throw new Error("call needs a method");
        const raw = positionals.slice(2).join(" ");
        const params = raw ? (JSON.parse(raw) as Record<string, unknown>) : {};
        const r = await client.request(method, params);
        console.log(JSON.stringify(r, null, 2));
        return 0;
      }
      default:
        console.error(`unknown verb ${verb}\n${USAGE}`);
        return 2;
    }
  } catch (err) {
    console.error(err instanceof Error ? err.message : String(err));
    return 1;
  } finally {
    client.close();
  }
}

main(process.argv.slice(2)).then((code) => process.exit(code));
