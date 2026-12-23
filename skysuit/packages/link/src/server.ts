import { createServer, type IncomingMessage, type Server, type ServerResponse } from "node:http";
import type { AddressInfo } from "node:net";
import type { SkinVoice } from "@skysuit/contracts";
import { WireClient, type WireState } from "@skysuit/wire";
import { DeviceRegistry } from "./devices.js";
import { appendDeviceUtterance, appendReply, appendSpokenLine, clearPhoneLive, upsertPhoneLive, wavDurationMs } from "./duplex.js";
import { editEntry } from "./edits.js";
import { listSkins, setActiveSkin } from "./skins.js";
import { renderAlignedLine, renderLineVoice, spokenForm, type AlignedLine } from "./speak.js";
import { composeLinkState, readActiveSkin, readAgentVoice, readPronunciations, readSuitFiles, readWidgetScript, writeMuteGate, type DeviceRegistration, type LinkState } from "./state.js";
import { checkLinkToken, tokenFromHeaders } from "./token.js";

/**
 * THE LINK SERVER — the suit's network door, for the iPhone companion.
 *
 * The wire itself is a unix-domain socket (`<data>/wire.sock`) — only a
 * process on the Mac can open it. A phone cannot. So this door serves the
 * suit's own state as plain HTTP/JSON on the LAN and the tailnet:
 *
 *   GET  /state     the suit as the phone draws it (one JSON snapshot; ?id=<device> picks its reply)
 *   GET  /widget    the agent-written iOS widget: { at, source, state } (source = <data>/widget.js)
 *   GET  /devices   the device registry: the Mac (host) + every phone (companion)
 *   POST /device    a phone heartbeat: { id, name, model, systemVersion, battery }
 *   POST /gone      a phone leaving: { id }
 *   POST /say       the phone's mouth: { id, text } -> a wearer utterance stamped with its device
 *   POST /live      the phone's LIVE recognized speech: { id, text, on? } -> <data>/transcript/phone-live.json
 *   POST /reply     the agent's line for a device: { device, text, askAt? } -> <data>/replies.jsonl
 *   POST /mic       the phone's suit-mic control: { mic: "mac", on } -> <data>/mute.json (the Mac app watches the gate)
 *   POST /edit      the wearer's correction of a chat bubble: { at, sourceId?, text, by? } -> live.json + ledger + corrections.jsonl
 *   GET  /speak     the Mac's configured voice renders a line to a WAV (`?text=`), for the phone to play
 *   GET  /align     the same render WITH per-word offsets (`?text=` → JSON audioB64 + words + durationMs) — the phone's karaoke
 *
 * DUPLEX: the phone both hears (`GET /state`) and speaks (`POST /say`,
 * plus a reply addressed to it via `POST /reply`). The wire stays read-only
 * here: it asks the wire for `state` (version, seat, speaking) and reads and
 * appends to the suit's own transcript files — the link adds no second store.
 *
 * PASSWORD: every request must carry the door's token
 * (`Authorization: Bearer <token>` or `X-Skysuit-Token: <token>`) — without it
 * every route answers 401. The token is `<data>/link-token` (0600; see
 * token.ts), so a passer-by on the network cannot read the suit or drive it.
 */

export const DEFAULT_PORT = 8790;

export interface LinkServerOptions {
  dataDir: string;
  /** the skysuit root — where skins/ + config/ live (the Mac's active skin) */
  root?: string;
  socketPath: string;
  port?: number;
  /** bind address (default 127.0.0.1 — loopback; pass --bind tailscale or an explicit address) */
  bind?: string;
  /** THE DOOR'S PASSWORD — required; every request must present it (see token.ts) */
  token: string;
  ttlMs?: number;
  registry?: DeviceRegistry;
  /** test seam: answer the wire state without a socket (default: the real wire) */
  readWire?: () => Promise<WireState | null>;
  /** test seam: render the Mac's voice to WAV (default: `renderLineVoice`) */
  speak?: (text: string, voice?: SkinVoice | null) => Promise<Buffer>;
  /** test seam: render the Mac's voice WITH word offsets (default: `renderAlignedLine`) */
  align?: (text: string, voice?: SkinVoice | null) => Promise<AlignedLine | null>;
}

export interface LinkServer {
  server: Server;
  registry: DeviceRegistry;
  port: number;
  state(device?: string): Promise<LinkState>;
  close(): Promise<void>;
}

export async function wireStateFrom(socketPath: string): Promise<WireState | null> {
  const client = new WireClient({ socketPath, timeoutMs: 2000 });
  try {
    return await client.state();
  } catch {
    return null;
  } finally {
    client.close();
  }
}

function sendJson(res: ServerResponse, status: number, body: unknown): void {
  const text = `${JSON.stringify(body)}\n`;
  res.writeHead(status, {
    "content-type": "application/json; charset=utf-8",
    "content-length": Buffer.byteLength(text),
    "cache-control": "no-store",
  });
  res.end(text);
}

function readBody(req: IncomingMessage, maxBytes = 16_384): Promise<string> {
  return new Promise((resolvePromise, rejectPromise) => {
    let size = 0;
    const chunks: Buffer[] = [];
    req.on("data", (chunk: Buffer) => {
      size += chunk.length;
      if (size > maxBytes) {
        rejectPromise(new Error("body too large"));
        req.destroy();
        return;
      }
      chunks.push(chunk);
    });
    req.on("end", () => resolvePromise(Buffer.concat(chunks).toString("utf8")));
    req.on("error", (err) => rejectPromise(err));
  });
}

export async function createLinkServer(options: LinkServerOptions): Promise<LinkServer> {
  const token = options.token?.trim();
  if (!token) {
    throw new Error("the link is password-protected: createLinkServer needs a token (see ensureLinkToken in token.ts)");
  }
  const registry =
    options.registry ??
    new DeviceRegistry({
      ttlMs: options.ttlMs ?? 30_000,
      writePath: options.dataDir ? `${options.dataDir}/devices.json` : undefined,
    });
  const readWire = options.readWire ?? (() => wireStateFrom(options.socketPath));

  async function state(device?: string): Promise<LinkState> {
    const now = new Date();
    const wire = await readWire();
    const files = readSuitFiles(options.dataDir, wire);
    const devices = registry.devices(now);
    const skin = options.root ? readActiveSkin(options.root, options.dataDir) : null;
    const voice = options.root ? readAgentVoice(options.root, options.dataDir) : null;
    return composeLinkState({ at: now, files, host: devices[0]!, devices, skin, voice, ...(device ? { device } : {}) });
  }

  const server = createServer((req, res) => {
    void handle(req, res).catch((err: unknown) => {
      if (!res.headersSent) sendJson(res, 500, { ok: false, error: err instanceof Error ? err.message : String(err) });
      else res.end();
    });
  });

  async function handle(req: IncomingMessage, res: ServerResponse): Promise<void> {
    // THE PASSWORD GATE — before any route: no token, 401 (with WWW-Authenticate).
    if (!checkLinkToken(tokenFromHeaders(req.headers), token)) {
      const text = `${JSON.stringify({ ok: false, error: "the link is password-protected — send Authorization: Bearer <the door's token>" })}\n`;
      res.writeHead(401, {
        "content-type": "application/json; charset=utf-8",
        "content-length": Buffer.byteLength(text),
        "cache-control": "no-store",
        "www-authenticate": 'Bearer realm="skysuit-link"',
      });
      res.end(text);
      return;
    }
    const url = new URL(req.url ?? "/", "http://link.local");
    const path = url.pathname.replace(/\/+$/, "") || "/";

    if (req.method === "GET" && path === "/") {
      const text =
        "skysuit link — the suit's network door for the iPhone companion\n" +
        "  (every route requires the door's token: Authorization: Bearer <token>)\n" +
        "  GET  /state     the suit's state (JSON; ?id=<device> picks that device's reply)\n" +
        "  GET  /widget    the agent-written iOS widget: { at, source, state } (source = <data>/widget.js)\n" +
        "  GET  /devices   the device registry (host + companions, JSON)\n" +
        "  POST /device    a phone heartbeat { id, name, model, systemVersion, battery }\n" +
        "  POST /gone      a phone leaving { id }\n" +
        "  POST /say       the phone speaks { id, text } -> a transcript utterance stamped with its device\n" +
        "  POST /live      the phone's live recognized speech { id, text, on? } -> <data>/transcript/phone-live.json\n" +
        "  POST /reply     an agent line for a device { device, text, askAt? } -> <data>/replies.jsonl\n" +
        "  POST /mic       the suit's mic from the phone { mic: \"mac\", on } -> <data>/mute.json\n" +
        "  POST /edit      edit a chat bubble { at, sourceId?, text, by? } -> the corrected row on both ends\n" +
        "  GET  /skins     the skin deck: { active, skins: [{ id, name }] } (Settings on the phone)\n" +
        "  POST /skin      set the Mac's active skin { skin: \"<id>\" } -> <data>/skin-pick.json\n" +
        "  GET  /speak     the Mac's configured voice renders a line to a WAV (?text=) for the phone to play\n" +
        "  GET  /align     the Mac's voice WITH per-word offsets (?text=) — the phone's karaoke\n";
      res.writeHead(200, { "content-type": "text/plain; charset=utf-8" });
      res.end(text);
      return;
    }

    if (req.method === "GET" && path === "/state") {
      const asked = url.searchParams.get("id")?.trim() || undefined;
      sendJson(res, 200, await state(asked));
      return;
    }

    // THE PHONE SPEAKS IN THE MAC'S VOICE — the same voice configured on the
    // computer is the one the iPhone plays: the Mac renders the
    // line with its own configured skin voice (`readAgentVoice` — the same
    // agent skin's `voice` block the Mac app's `say` uses) and returns a WAV
    // the phone plays; the phone's own AVSpeech is only the fallback.
    if (req.method === "GET" && path === "/speak") {
      const text = (url.searchParams.get("text") ?? "").trim();
      if (!text) {
        sendJson(res, 400, { ok: false, error: "speak needs text (?text=)" });
        return;
      }
      if (text.length > 2000) {
        sendJson(res, 413, { ok: false, error: "speak text is too long (max 2000 chars)" });
        return;
      }
      try {
        const voice = options.root ? readAgentVoice(options.root, options.dataDir) : null;
        const aliases = options.root ? readPronunciations(options.root) : [];
        const render = options.speak ?? renderLineVoice;
        const wav = await render(spokenForm(text, aliases), voice);
        if (!wav || wav.byteLength === 0) {
          sendJson(res, 503, { ok: false, error: "the Mac's voice rendered nothing" });
          return;
        }
        console.log(`speak: ${text.length} chars → ${wav.byteLength} bytes (${voice?.say ?? voice?.voice ?? "say"})`);
        // THE PHONE IS ABOUT TO SAY THIS LINE through its own speaker — the
        // suit's voice in the room → the SAME spoken log the Mac voice writes
        // (`SpokenLog`), so the echo matchers tell this reply heard back
        // through the phone mic from the wearer's own words, and its live
        // partials never count as the wearer (otherwise the iPhone mic picks up
        // the agent's speech and it triggers as wearer input).
        appendSpokenLine(options.dataDir, spokenForm(text, aliases), {
          voice: voice?.say ?? voice?.voice ?? "say",
          durationMs: wavDurationMs(wav),
        });
        res.writeHead(200, {
          "content-type": "audio/wav",
          "content-length": wav.byteLength,
          "cache-control": "no-store",
        });
        res.end(wav);
      } catch (err) {
        sendJson(res, 503, { ok: false, error: err instanceof Error ? err.message : String(err) });
      }
      return;
    }

    // THE PHONE'S KARAOKE — the agent's spoken words light up on the iPhone:
    // the SAME Mac voice render as /speak, WITH the per-word offsets — the
    // local voice bridge's POST /align returns the WAV (base64) and each
    // spoken word's startMs/endMs; the phone plays that WAV with AVAudioPlayer
    // and its own currentTime lights the reply's words, like the Mac does.
    if (req.method === "GET" && path === "/align") {
      const text = (url.searchParams.get("text") ?? "").trim();
      if (!text) {
        sendJson(res, 400, { ok: false, error: "align needs text (?text=)" });
        return;
      }
      if (text.length > 2000) {
        sendJson(res, 413, { ok: false, error: "align text is too long (max 2000 chars)" });
        return;
      }
      try {
        const voice = options.root ? readAgentVoice(options.root, options.dataDir) : null;
        const aliases = options.root ? readPronunciations(options.root) : [];
        const render = options.align ?? renderAlignedLine;
        const aligned = await render(spokenForm(text, aliases), voice);
        if (!aligned || !aligned.wav || aligned.wav.byteLength === 0) {
          sendJson(res, 503, { ok: false, error: "the Mac's voice rendered nothing" });
          return;
        }
        console.log(
          `align: ${text.length} chars → ${aligned.words.length} words, ${aligned.durationMs} ms (${
            voice?.say ?? voice?.voice ?? "say"
          })`
        );
        sendJson(res, 200, {
          audioB64: aligned.wav.toString("base64"),
          durationMs: aligned.durationMs,
          words: aligned.words,
        });
      } catch (err) {
        sendJson(res, 503, { ok: false, error: err instanceof Error ? err.message : String(err) });
      }
      return;
    }

    // THE SKIN DECK FROM THE PHONE — the wearer can change the skin from the
    // iPhone too: the iPhone's Settings
    // screen lists every installed skin and sets one; the pick is the SAME
    // `<data>/skin-pick.json` the Mac app's menu writes, and the Mac app
    // watches that file (AppController.reloadSkinPick) — so the phone changes
    // the suit's skin on both screens.
    if (req.method === "GET" && path === "/skins") {
      if (!options.root) {
        sendJson(res, 503, { ok: false, error: "the link was started without a root — no skins to list" });
        return;
      }
      sendJson(res, 200, listSkins(options.root, options.dataDir));
      return;
    }

    if (req.method === "POST" && path === "/skin") {
      if (!options.root) {
        sendJson(res, 503, { ok: false, error: "the link was started without a root — cannot set a skin" });
        return;
      }
      let body: unknown;
      try {
        body = JSON.parse(await readBody(req));
      } catch {
        sendJson(res, 400, { ok: false, error: "body must be JSON" });
        return;
      }
      const o = (typeof body === "object" && body !== null ? body : {}) as { skin?: unknown };
      const skin = typeof o.skin === "string" ? o.skin.trim() : "";
      if (!skin) {
        sendJson(res, 400, { ok: false, error: "skin needs an id: { skin: \"<id>\" }" });
        return;
      }
      try {
        const deck = setActiveSkin(options.root, options.dataDir, skin);
        sendJson(res, 200, { ok: true, ...deck });
      } catch (err) {
        sendJson(res, 404, { ok: false, error: err instanceof Error ? err.message : String(err) });
      }
      return;
    }

    if (req.method === "GET" && path === "/widget") {
      const now = new Date();
      sendJson(res, 200, { at: now.toISOString(), source: readWidgetScript(options.dataDir), state: await state() });
      return;
    }

    if (req.method === "GET" && path === "/devices") {
      const now = new Date();
      sendJson(res, 200, { at: now.toISOString(), devices: registry.devices(now) });
      return;
    }

    if (req.method === "POST" && path === "/device") {
      let body: unknown;
      try {
        body = JSON.parse(await readBody(req));
      } catch {
        sendJson(res, 400, { ok: false, error: "body must be JSON" });
        return;
      }
      if (typeof body !== "object" || body === null || Array.isArray(body)) {
        sendJson(res, 400, { ok: false, error: "body must be a JSON object" });
        return;
      }
      const now = new Date();
      const device = registry.register(body as DeviceRegistration, now);
      sendJson(res, 200, { ok: true, device, devices: registry.devices(now) });
      return;
    }

    if (req.method === "POST" && path === "/gone") {
      let body: unknown;
      try {
        body = JSON.parse(await readBody(req));
      } catch {
        sendJson(res, 400, { ok: false, error: "body must be JSON" });
        return;
      }
      const id = typeof body === "object" && body !== null ? (body as { id?: unknown }).id : undefined;
      const removed = typeof id === "string" ? registry.remove(id) : false;
      if (removed && typeof id === "string") clearPhoneLive(options.dataDir, id);
      sendJson(res, 200, { ok: true, removed });
      return;
    }

    // ---- DUPLEX ------------------------------------------------------------

    // UPLINK: the phone speaks. The utterance lands in the suit's own transcript
    // stamped with the device it came from.
    if (req.method === "POST" && path === "/say") {
      let body: unknown;
      try {
        body = JSON.parse(await readBody(req));
      } catch {
        sendJson(res, 400, { ok: false, error: "body must be JSON" });
        return;
      }
      const o = (typeof body === "object" && body !== null ? body : {}) as { id?: unknown; text?: unknown };
      const id = typeof o.id === "string" ? o.id.trim() : "";
      const text = typeof o.text === "string" ? o.text.trim() : "";
      if (!id) {
        sendJson(res, 400, { ok: false, error: "say needs a device id (from POST /device)" });
        return;
      }
      if (!text) {
        sendJson(res, 400, { ok: false, error: "say needs text" });
        return;
      }
      const now = new Date();
      const device = registry.devices(now).find((d) => d.id === id);
      if (!device) {
        sendJson(res, 404, { ok: false, error: `unknown device ${id} — register it with POST /device first` });
        return;
      }
      const entry = appendDeviceUtterance({
        dataDir: options.dataDir,
        device: { id: device.id, name: device.name, role: device.role, platform: device.platform },
        text,
        now,
      });
      // the final replaces the phone's open live caption — the interim row goes clear
      clearPhoneLive(options.dataDir, device.id, now);
      sendJson(res, 200, { ok: true, entry, device });
      return;
    }

    // THE PHONE'S LIVE RECOGNIZED SPEECH:
    // the in-flight partial transcript while the phone's own mic is still
    // recognizing — so the Mac draws the same live caption even while its own
    // mic is off. `text` upserts the phone's ONE open interim row; an empty
    // text (or `on: false`) removes it (mic off · phrase held or cancelled).
    if (req.method === "POST" && path === "/live") {
      let body: unknown;
      try {
        body = JSON.parse(await readBody(req));
      } catch {
        sendJson(res, 400, { ok: false, error: "body must be JSON" });
        return;
      }
      const o = (typeof body === "object" && body !== null ? body : {}) as { id?: unknown; text?: unknown; on?: unknown };
      const id = typeof o.id === "string" ? o.id.trim() : "";
      if (!id) {
        sendJson(res, 400, { ok: false, error: "live needs a device id (from POST /device)" });
        return;
      }
      const now = new Date();
      const device = registry.devices(now).find((d) => d.id === id);
      if (!device) {
        sendJson(res, 404, { ok: false, error: `unknown device ${id} — register it with POST /device first` });
        return;
      }
      const text = typeof o.text === "string" ? o.text.replace(/\s+/g, " ").trim() : "";
      if (o.on === false || !text) {
        const cleared = clearPhoneLive(options.dataDir, device.id, now);
        sendJson(res, 200, { ok: true, live: null, cleared });
        return;
      }
      const entry = upsertPhoneLive({
        dataDir: options.dataDir,
        device: { id: device.id, name: device.name, role: device.role, platform: device.platform },
        text,
        now,
      });
      sendJson(res, 200, { ok: true, live: entry });
      return;
    }

    // DOWNLINK: an agent line addressed TO a device (what `yarn wire say --device <id>` posts).
    if (req.method === "POST" && path === "/reply") {
      let body: unknown;
      try {
        body = JSON.parse(await readBody(req));
      } catch {
        sendJson(res, 400, { ok: false, error: "body must be JSON" });
        return;
      }
      const o = (typeof body === "object" && body !== null ? body : {}) as {
        device?: unknown;
        text?: unknown;
        askAt?: unknown;
        speaker?: unknown;
      };
      const device = typeof o.device === "string" ? o.device.trim() : "";
      const text = typeof o.text === "string" ? o.text.trim() : "";
      if (!device) {
        sendJson(res, 400, { ok: false, error: "reply needs a target device id" });
        return;
      }
      if (!text) {
        sendJson(res, 400, { ok: false, error: "reply needs text" });
        return;
      }
      const now = new Date();
      const reply = appendReply({
        dataDir: options.dataDir,
        device,
        text,
        now,
        ...(typeof o.askAt === "string" && o.askAt.trim() ? { askAt: o.askAt.trim() } : {}),
        ...(typeof o.speaker === "string" && o.speaker.trim() ? { speaker: o.speaker.trim() } : {}),
      });
      sendJson(res, 200, { ok: true, reply });
      return;
    }

    // THE WEARER'S EDIT OF A CHAT BUBBLE: the phone taps a bubble and POSTs
    // the corrected words; the row's text changes in the live feed AND the
    // dated ledger (so the Mac app, the agent's watcher and the phone all read
    // the same words) and the STT
    // original + corrected pair is appended to <data>/transcript/corrections.jsonl.
    if (req.method === "POST" && path === "/edit") {
      let body: unknown;
      try {
        body = JSON.parse(await readBody(req));
      } catch {
        sendJson(res, 400, { ok: false, error: "body must be JSON" });
        return;
      }
      const o = (typeof body === "object" && body !== null ? body : {}) as {
        at?: unknown;
        sourceId?: unknown;
        text?: unknown;
        by?: unknown;
      };
      const at = typeof o.at === "string" ? o.at.trim() : "";
      const text = typeof o.text === "string" ? o.text.trim() : "";
      if (!at) {
        sendJson(res, 400, { ok: false, error: "edit needs the row's at instant" });
        return;
      }
      if (!text) {
        sendJson(res, 400, { ok: false, error: "edit needs text" });
        return;
      }
      const result = editEntry({
        dataDir: options.dataDir,
        at,
        ...(typeof o.sourceId === "string" && o.sourceId.trim() ? { sourceId: o.sourceId.trim() } : {}),
        text,
        ...(typeof o.by === "string" && o.by.trim() ? { by: o.by.trim() } : {}),
      });
      if (!result) {
        sendJson(res, 404, { ok: false, error: `no transcript row at ${at} in the live ring` });
        return;
      }
      sendJson(res, 200, { ok: true, ...result });
      return;
    }

    // THE SUIT'S MIC, FROM THE PHONE:
    // the phone's "Mac mic" chip toggles the suit's ACTIVE LISTENING master gate
    // — the same file the Mac app writes and the
    // camera watch reads. The Mac app watches the gate (AppController.reloadMuteGate),
    // so the flip lands on the suit at once (off stops mic, webcam and vision; on
    // lets each follow its own preference). The phone's OWN mic (`mic: "phone"`) is
    // local to the phone and never calls this door.
    if (req.method === "POST" && path === "/mic") {
      let body: unknown;
      try {
        body = JSON.parse(await readBody(req));
      } catch {
        sendJson(res, 400, { ok: false, error: "body must be JSON" });
        return;
      }
      const o = (typeof body === "object" && body !== null ? body : {}) as { id?: unknown; mic?: unknown; on?: unknown; muted?: unknown };
      const mic = typeof o.mic === "string" ? o.mic.trim() : "mac";
      if (mic !== "mac") {
        sendJson(res, 400, {
          ok: false,
          error: `mic "${mic}" is not a link control — only "mac" (the suit's mic) is; the phone's own mic is local to the phone`,
        });
        return;
      }
      const on = typeof o.on === "boolean" ? o.on : typeof o.muted === "boolean" ? !o.muted : null;
      if (on === null) {
        sendJson(res, 400, { ok: false, error: "mic needs on: true|false" });
        return;
      }
      const gate = writeMuteGate(options.dataDir, !on);
      // ONE LINE PER /mic: who flipped the suit's mute gate and to what — the
      // Mac's Skysuit.log only sees the gate file change ("unmuted from the
      // link"), not the request that caused it — this line makes unexpected
      // flips (e.g. two in quick succession) traceable to their sender.
      console.log(
        `mic: mac on=${on} → muted=${gate.muted === true} id=${typeof o.id === "string" ? o.id : "?"} from=${req.socket.remoteAddress ?? "?"} at=${new Date().toISOString()}`,
      );
      sendJson(res, 200, { ok: true, mic: "mac", muted: gate.muted === true, on: !gate.muted });
      return;
    }

    sendJson(res, 404, { ok: false, error: `no route: ${req.method ?? "GET"} ${path}` });
  }

  const port = options.port ?? DEFAULT_PORT;
  const bind = options.bind ?? "127.0.0.1";
  await new Promise<void>((resolvePromise, rejectPromise) => {
    server.once("error", rejectPromise);
    server.listen(port, bind, () => {
      server.off("error", rejectPromise);
      resolvePromise();
    });
  });

  const actualPort = (server.address() as AddressInfo | null)?.port ?? port;

  return {
    server,
    registry,
    port: actualPort,
    state,
    close: () =>
      new Promise<void>((resolvePromise) => {
        server.close(() => resolvePromise());
        server.closeAllConnections?.();
      }),
  };
}
