import test from "node:test";
import assert from "node:assert/strict";
import { mkdirSync, mkdtempSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { defaultConfig } from "@skysuit/config";
import { activeAgentName, addressedNames, buildAsr, createListenListener, endpointLanguage, parseArgs, resolveListenRoot } from "./listen-cli.js";

test("parseArgs: root, config, run-ms, json; an unknown option is named", () => {
  const opts = parseArgs(["--root", "/tmp/rig", "--run-ms", "250", "--json"]);
  assert.equal(opts.root, "/tmp/rig");
  assert.equal(opts.runMs, 250);
  assert.equal(opts.json, true);
  assert.throws(() => parseArgs(["--nope"]), /unknown option --nope/);
  assert.throws(() => parseArgs(["--run-ms", "zero"]), /positive number/);
});

test("buildAsr: whisper-cli needs a modelPath; endpoint builds without a key; unknown engine named", () => {
  assert.throws(() => buildAsr(undefined), /audio\.asr is not configured/);
  assert.throws(() => buildAsr({ engine: "whisper-cli" }), /needs modelPath/);
  const local = buildAsr({ engine: "whisper-cli", modelPath: "/models/ggml-small.en.bin", language: "en" });
  assert.equal(local.id, "whisper-cli");
  const remote = buildAsr({ engine: "endpoint", url: "http://127.0.0.1:8001/v1/audio/transcriptions", model: "mlx-whisper" });
  assert.equal(remote.id, "whisper-http");
  assert.throws(() => buildAsr({ engine: "nope" } as never), /unknown audio\.asr\.engine "nope"/);
});

test("buildAsr: a relative modelPath resolves against root (the skysuit audio install wiring)", () => {
  const asr = buildAsr({ engine: "whisper-cli", modelPath: "./data/models/audio/whisper/ggml-small.bin" }, "/tmp/skysuit-root");
  assert.equal(
    (asr as unknown as { modelPath: string }).modelPath,
    "/tmp/skysuit-root/data/models/audio/whisper/ggml-small.bin",
  );
});

test("createListenListener wires the spool + ASR + listener over a config; start() listens to the manifest's sources", async () => {
  const root = mkdtempSync(join(tmpdir(), "skysuit-listen-"));
  const spool = join(root, "data", "audio", "spool");
  mkdirSync(spool, { recursive: true });
  writeFileSync(
    join(spool, "sources.json"),
    JSON.stringify({ at: new Date().toISOString(), sampleRate: 16_000, sources: [{ id: "mic", kind: "microphone", label: "Microphone" }] }),
  );
  const config = defaultConfig();
  const wiring = createListenListener(config, root);
  assert.equal(wiring.spoolDir, spool);
  assert.equal(wiring.transcriptDir, join(root, "data", "transcript"));
  const started = await wiring.listener.start();
  assert.deepEqual(started.map((s) => s.id), ["mic"]);
  await wiring.listener.stop();
  await wiring.listener.idle();
});

test("the default config carries audio.asr (a local WhisperLiveKit endpoint)", () => {
  const c = defaultConfig();
  assert.equal(c.audio.asr?.engine, "endpoint");
  assert.equal(c.audio.asr?.url, "http://127.0.0.1:8001/v1/audio/transcriptions");
});

test("parseArgs: --quiet is accepted (the Mac app runs the listener with it)", () => {
  const opts = parseArgs(["--root", "/tmp/rig", "--quiet"]);
  assert.equal(opts.quiet, true);
  assert.equal(parseArgs([]).quiet, false);
});

test("resolveListenRoot: a bundle root resolves to the user's Skysuit home; a checkout stays in place", () => {
  const bundle = mkdtempSync(join(tmpdir(), "skysuit-listen-bundle-"));
  mkdirSync(join(bundle, "skysuit", "packages"), { recursive: true });
  const home = mkdtempSync(join(tmpdir(), "skysuit-listen-home-"));
  assert.equal(resolveListenRoot(bundle, { SKYSUIT_HOME: home }), home);
  // a checkout has package.json beside skysuit/packages — its own config/data stay in place
  writeFileSync(join(bundle, "package.json"), "{}");
  assert.equal(resolveListenRoot(bundle, { SKYSUIT_HOME: home }), bundle);
});

test("addressedNames: config.identity.name plus the ACTIVE roster agent's name ", () => {
  const root = mkdtempSync(join(tmpdir(), "skysuit-listen-names-"));
  const data = join(root, "data");
  mkdirSync(data, { recursive: true });
  const config = defaultConfig();
  assert.equal(config.identity.name, "Skysuit");
  assert.deepEqual(addressedNames(config, root), ["Skysuit"], "no roster file: the config name alone");

  writeFileSync(
    join(data, "agents.json"),
    JSON.stringify({
      active: "agent",
      agents: [
        { id: "agent", name: "Agent", provider: "openai", model: "gpt-5.4", skin: "default" },
        { id: "muse", name: "Muse", provider: "openai", model: "gpt-5.4", skin: "default" },
      ],
    }),
  );
  assert.deepEqual(addressedNames(config, root), ["Skysuit", "Agent"], "the wizard name is in the list beside the config name");
  assert.equal(addressedNames(config, root).includes("Muse"), false, "an INACTIVE agent's name is not addressed");
  assert.equal(activeAgentName(data), "Agent");

  // the config name may already BE the agent's name (activation writes it) — deduped
  config.identity.name = "Agent";
  assert.deepEqual(addressedNames(config, root), ["Agent"]);
  config.identity.name = "Skysuit";

  // a stopped roster (active null) adds nothing; garbage is ignored
  writeFileSync(join(data, "agents.json"), JSON.stringify({ active: null, agents: [{ id: "agent", name: "Agent" }] }));
  assert.deepEqual(addressedNames(config, root), ["Skysuit"]);
  writeFileSync(join(data, "agents.json"), "{not json");
  assert.deepEqual(addressedNames(config, root), ["Skysuit"]);
});

test("createListenListener exposes the addressed names (config + active roster agent)", async () => {
  const root = mkdtempSync(join(tmpdir(), "skysuit-listen-addr-"));
  const spool = join(root, "data", "audio", "spool");
  mkdirSync(spool, { recursive: true });
  writeFileSync(
    join(spool, "sources.json"),
    JSON.stringify({ at: new Date().toISOString(), sampleRate: 16_000, sources: [{ id: "mic", kind: "microphone", label: "Microphone" }] }),
  );
  writeFileSync(
    join(root, "data", "agents.json"),
    JSON.stringify({ active: "agent", agents: [{ id: "agent", name: "Agent", provider: "local", model: "m", skin: "default" }] }),
  );
  const wiring = createListenListener(defaultConfig(), root);
  assert.deepEqual(wiring.addressedNames, ["Skysuit", "Agent"]);
  await wiring.listener.stop();
  await wiring.listener.idle();
});

test("buildAsr: audio.asr.languages reaches WhisperCliAsr; a one-language list names the endpoint's language", () => {
  const local = buildAsr({
    engine: "whisper-cli",
    modelPath: "/models/ggml-small.bin",
    language: "auto",
    languages: ["en", "he"],
  }) as unknown as { languages: string[]; language: string };
  assert.deepEqual(local.languages, ["en", "he"]);
  assert.equal(local.language, "auto");
  assert.equal(endpointLanguage({ engine: "endpoint", language: "auto", languages: ["he"] }), "he");
  assert.equal(endpointLanguage({ engine: "endpoint", language: "auto", languages: ["en", "he"] }), "auto");
  assert.equal(endpointLanguage({ engine: "endpoint", languages: ["en", "he"] }), undefined);
  assert.equal(endpointLanguage({ engine: "endpoint", language: "fr", languages: ["en", "he"] }), "fr");
});
