import test from "node:test";
import assert from "node:assert/strict";
import { mkdtempSync, mkdirSync, copyFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join, resolve } from "node:path";
import { loadSkins, mixSkins, SkinRegistry, validateSkin } from "./index.js";

const EXAMPLES = resolve(import.meta.dirname, "../examples");
/** the repo's drop-in skins dir — what the Mac app reads (skins/<id>/skin.json) */
const REPO_SKINS = resolve(import.meta.dirname, "../../../../skins");

test("the two shipped example skins load and validate", () => {
  const skins = loadSkins(EXAMPLES);
  assert.deepEqual([...skins.keys()].sort(), ["default", "skysuit-demo"]);
  assert.equal(skins.get("default")!.states!.listening!.look.bar, "wave");
  assert.ok(skins.get("skysuit-demo")!.palette.accent);
});

test("mixSkins layers palette/states/actions/behaviours in realtime order", () => {
  const base = { id: "a", name: "A", version: "1", palette: { ink: "#fff", accent: "#111" }, states: { idle: { look: { bar: "dot", ink: "var:ink" } } }, actions: [{ id: "wake", label: "Wake" }], behaviours: [{ id: "reticle", description: "ring" }] };
  const layer = { id: "b", name: "B", version: "1", palette: { accent: "#222" }, states: { idle: { look: { bar: "pill" } } }, actions: [{ id: "annotate", label: "Annotate" }], behaviours: [{ id: "pulse", description: "pulse" }] };
  const mixed = mixSkins(base, layer);
  assert.equal(mixed.id, "a+b");
  assert.deepEqual(mixed.palette, { ink: "#fff", accent: "#222" });
  assert.deepEqual(mixed.states!.idle!.look, { bar: "pill", ink: "var:ink" });
  assert.deepEqual(mixed.actions!.map((a) => a.id), ["wake", "annotate"]);
  assert.deepEqual(mixed.behaviours!.map((b) => b.id), ["reticle", "pulse"]);

  const skins = loadSkins(EXAMPLES);
  const examples = mixSkins(skins.get("default")!, skins.get("skysuit-demo")!);
  assert.equal(examples.states!.idle!.look.bar, "pill"); // the overlay skin wins on the same state
  assert.equal(examples.actions!.length, 4); // 2 base + 2 overlay
});

test("SkinRegistry.activate swaps and mixes; an unknown id refuses by name", () => {
  const skins = loadSkins(EXAMPLES);
  const reg = new SkinRegistry([...skins.values()]);
  assert.equal(reg.activate("skysuit-demo").id, "skysuit-demo");
  const mix = reg.activate(["default", "skysuit-demo"]);
  assert.equal(mix.id, "default+skysuit-demo");
  assert.throws(() => reg.activate("nope"), /skin 'nope' is not available — installed: default, skysuit-demo/);
});

test("a skin missing its id is refused with the file named", () => {
  const dir = mkdtempSync(join(tmpdir(), "skysuit-skin-"));
  mkdirSync(join(dir, "broken"));
  const bad = join(dir, "broken", "skin.json");
  copyFileSync(join(EXAMPLES, "default", "skin.json"), bad);
  assert.throws(() => validateSkin({ name: "x", version: "1", palette: {} }, bad), /missing id/);
});

test("the repo skins/ examples (hal-9000, b13, cylon, notch-*, te-*) load, validate and mix", () => {
  const skins = loadSkins(REPO_SKINS);
  assert.deepEqual([...skins.keys()].sort(), ["b13", "cylon", "hal-9000", "notch-drop", "notch-drop-compact", "notch-pod", "notch-wings", "te-lcd", "te-paper", "wheatley"]);
  // notch-pod: the connected-to-notch compact pod
  const notchPod = skins.get("notch-pod")!;
  assert.equal(notchPod.behaviours!.some((b) => b.id === "notch-pod"), true);
  assert.equal(notchPod.palette.accent, "#00d2f8");
  // notch-drop: the connected-to-notch pair
  const notchDrop = skins.get("notch-drop")!;
  assert.equal(notchDrop.behaviours!.some((b) => b.id === "notch-face"), true);
  assert.equal(notchDrop.palette.accent, "#54a5ff");
  // notch-wings: the minimal sky-wings variation
  const notchWings = skins.get("notch-wings")!;
  assert.equal(notchWings.behaviours!.some((b) => b.id === "notch-wings"), true);
  assert.equal(notchWings.palette.accent, "#56e1ff");
  // te-lcd / te-paper: the Teenage-Engineering device, dot-matrix LCD and ePaper
  const teLcd = skins.get("te-lcd")!;
  assert.equal(teLcd.behaviours!.some((b) => b.id === "te-lcd"), true);
  assert.equal(teLcd.palette.accent, "#ff9f2e");
  const tePaper = skins.get("te-paper")!;
  assert.equal(tePaper.behaviours!.some((b) => b.id === "te-paper"), true);
  assert.equal(tePaper.palette.accent, "#f05824");
  // the TE skins draw their own artwork per state
  // (idle / listening / thinking / acting)
  assert.deepEqual(teLcd.face, {
    image: "face-idle.png",
    states: { listening: "face-listening.png", thinking: "face-thinking.png", acting: "face-acting.png" },
  });
  assert.deepEqual(tePaper.face, {
    image: "face-idle.png",
    states: { listening: "face-listening.png", thinking: "face-thinking.png", acting: "face-acting.png" },
  });
  // wheatley: the floating sphere that spins on its axis and bobs
  const wheatley = skins.get("wheatley")!;
  assert.equal(wheatley.behaviours!.some((b) => b.id === "wheatley-orb"), true);
  assert.equal(wheatley.palette.accent, "#3fa9ff");
  assert.equal(wheatley.voice!.say, "Daniel");
  // the connected-to-notch skins size their own avatar slot to the full notch
  // width; a skin with no `slot` keeps the default half-notch lens
  assert.deepEqual(skins.get("notch-pod")!.slot, { width: "notch" }, "notch-pod slot");
  assert.deepEqual(skins.get("te-lcd")!.slot, { width: "notch" }, "te-lcd slot");
  assert.deepEqual(skins.get("te-paper")!.slot, { width: "notch" }, "te-paper slot");
  // notch-drop: the reference artwork itself — a resting
  // (compact) and an awake (expanded) face artwork; the awake pod is
  // scaled down ~50% while the compact tab stays notch-wide (`face.idleSpan`
  // 1.077); the new artwork's slot is the notch width itself (span 1.0)
  // and its top collar spans it flush
  assert.deepEqual(notchDrop.slot, { width: "notch", span: 1.0 });
  assert.deepEqual(notchDrop.face, { image: "face-expanded.png", idle: "face-compact.png", idleSpan: 1.077 });
  // notch-drop-compact: the SAME artwork, compact-only — it
  // never expands to the drop design, but does become active (face.expand false)
  const compact = skins.get("notch-drop-compact")!;
  assert.deepEqual(compact.face, {
    image: "face-expanded.png",
    idle: "face-compact.png",
    idleSpan: 1.077,
    expand: false,
  });
  assert.equal(compact.behaviours!.some((b) => b.id === "notch-face"), true);
  // notch-wings: the wings span 5.38 notch widths and the
  // skin carries its own face artwork (the reference cut out)
  assert.deepEqual(notchWings.slot, { width: "notch", span: 5.38 });
  assert.deepEqual(notchWings.face, { image: "face.png" });
  // cylon: Battlestar Galactica's red scanner-eye visor
  const cylon = skins.get("cylon")!;
  assert.equal(cylon.behaviours!.some((b) => b.id === "cylon-eye"), true);
  assert.equal(cylon.palette.accent, "#ff2b2b");
  assert.equal(skins.get("hal-9000")!.palette.accent, "#ff2b2b");
  // b13: an old CRT-monitor head + a girly-computerized voice
  const b13 = skins.get("b13")!;
  assert.equal(b13.behaviours!.some((b) => b.id === "crt-face"), true);
  assert.deepEqual(b13.voice, { say: "Samantha", rate: 205, pitch: 50 });
  const mixed = mixSkins(skins.get("cylon")!, skins.get("hal-9000")!);
  assert.equal(mixed.id, "cylon+hal-9000");
  assert.equal(mixed.palette.accent, "#ff2b2b"); // the layer wins the accent
  assert.equal(mixed.states!.listening!.look.bar, "pulse"); // and the state look it names
});

test("a skin's slot block validates, is carried by a mix, and a bad one is refused by name", () => {
  const base = validateSkin({ id: "a", name: "A", version: "1", palette: {}, slot: { width: "notch" } });
  assert.deepEqual(base.slot, { width: "notch" });
  const pts = validateSkin({ id: "b", name: "B", version: "1", palette: {}, slot: { width: 220 } });
  assert.deepEqual(pts.slot, { width: 220 });
  const layer = validateSkin({ id: "c", name: "C", version: "1", palette: {}, slot: { width: 160 } });
  assert.deepEqual(mixSkins(base, layer).slot, { width: 160 }); // the layer with a slot wins
  const plain = validateSkin({ id: "d", name: "D", version: "1", palette: {} });
  assert.equal(plain.slot, undefined);
  assert.deepEqual(mixSkins(base, plain).slot, { width: "notch" }); // a slot-less layer keeps the base
  assert.throws(() => validateSkin({ id: "e", name: "E", version: "1", palette: {}, slot: "wide" }, "e/skin.json"), /slot must be an object/);
  assert.throws(() => validateSkin({ id: "f", name: "F", version: "1", palette: {}, slot: { width: 0 } }, "f/skin.json"), /slot.width must be a positive number or "notch"/);
  assert.throws(() => validateSkin({ id: "g", name: "G", version: "1", palette: {}, slot: { width: "full" } }, "g/skin.json"), /slot.width must be a positive number or "notch"/);
  // a wide slot: `slot.span` multiplies the resolved width
  const wide = validateSkin({ id: "h", name: "H", version: "1", palette: {}, slot: { width: "notch", span: 5.38 } });
  assert.deepEqual(wide.slot, { width: "notch", span: 5.38 });
  assert.throws(() => validateSkin({ id: "i", name: "I", version: "1", palette: {}, slot: { width: "notch", span: 0 } }, "i/skin.json"), /slot.span must be a positive number/);
});

test("a skin's face artwork validates, is carried by a mix, and a bad one is refused by name", () => {
  const base = validateSkin({ id: "a", name: "A", version: "1", palette: {}, face: { image: "face.png" } });
  assert.deepEqual(base.face, { image: "face.png" });
  const plain = validateSkin({ id: "b", name: "B", version: "1", palette: {} });
  assert.equal(plain.face, undefined);
  assert.deepEqual(mixSkins(base, plain).face, { image: "face.png" }); // a face-less layer keeps the base
  const layer = validateSkin({ id: "c", name: "C", version: "1", palette: {}, face: { image: "art.png" } });
  assert.deepEqual(mixSkins(base, layer).face, { image: "art.png" }); // the layer with a face wins
  assert.throws(() => validateSkin({ id: "d", name: "D", version: "1", palette: {}, face: "face.png" }, "d/skin.json"), /face must be an object/);
  assert.throws(() => validateSkin({ id: "e", name: "E", version: "1", palette: {}, face: {} }, "e/skin.json"), /face.image must be a non-empty string/);
  // a resting artwork beside the awake one (the notch-drop pair)
  const two = validateSkin({ id: "f", name: "F", version: "1", palette: {}, face: { image: "a.png", idle: "b.png" } });
  assert.deepEqual(two.face, { image: "a.png", idle: "b.png" });
  assert.throws(() => validateSkin({ id: "g", name: "G", version: "1", palette: {}, face: { image: "a.png", idle: "" } }, "g/skin.json"), /face.idle must be a non-empty string/);
  // the resting artwork's own span in notch widths
  const spanned = validateSkin({ id: "h", name: "H", version: "1", palette: {}, face: { image: "a.png", idle: "b.png", idleSpan: 1.077 } });
  assert.deepEqual(spanned.face, { image: "a.png", idle: "b.png", idleSpan: 1.077 });
  const compactOnly = validateSkin({ id: "j", name: "J", version: "1", palette: {}, face: { image: "a.png", idle: "b.png", expand: false } });
  assert.deepEqual(compactOnly.face, { image: "a.png", idle: "b.png", expand: false });
  assert.throws(() => validateSkin({ id: "k", name: "K", version: "1", palette: {}, face: { image: "a.png", expand: "no" } }, "k/skin.json"), /face.expand must be a boolean/);
  assert.throws(() => validateSkin({ id: "i", name: "I", version: "1", palette: {}, face: { image: "a.png", idle: "b.png", idleSpan: 0 } }, "i/skin.json"), /face.idleSpan must be a positive number/);
  // per-state artwork overrides (state → image)
  const perState = validateSkin({ id: "m", name: "M", version: "1", palette: {}, face: { image: "a.png", states: { listening: "b.png" } } });
  assert.deepEqual(perState.face, { image: "a.png", states: { listening: "b.png" } });
  assert.throws(() => validateSkin({ id: "n", name: "N", version: "1", palette: {}, face: { image: "a.png", states: [] } }, "n/skin.json"), /face.states must be an object/);
  assert.throws(() => validateSkin({ id: "o", name: "O", version: "1", palette: {}, face: { image: "a.png", states: { idle: "" } } }, "o/skin.json"), /face.states.idle must be a non-empty string/);
});

test("a skin's voice block validates, is carried by a mix, and a bad one is refused by name", () => {
  const base = validateSkin({ id: "a", name: "A", version: "1", palette: {}, voice: { say: "Bubbles", rate: 180 } });
  assert.deepEqual(base.voice, { say: "Bubbles", rate: 180 });
  const layer = validateSkin({ id: "b", name: "B", version: "1", palette: {}, voice: { pitch: 50 } });
  const mixed = mixSkins(base, layer);
  assert.deepEqual(mixed.voice, { say: "Bubbles", rate: 180, pitch: 50 }); // field by field, the layer wins
  const silent = validateSkin({ id: "c", name: "C", version: "1", palette: {} });
  assert.equal(silent.voice, undefined);
  assert.deepEqual(mixSkins(base, silent).voice, { say: "Bubbles", rate: 180 }); // no voice in the layer ⇒ base kept
  assert.throws(() => validateSkin({ id: "d", name: "D", version: "1", palette: {}, voice: "loud" }, "d/skin.json"), /voice must be an object/);
  assert.throws(() => validateSkin({ id: "e", name: "E", version: "1", palette: {}, voice: { rate: -1 } }, "e/skin.json"), /voice.rate must be a positive number/);
  const cbox = validateSkin({ id: "f", name: "F", version: "1", palette: {}, voice: { engine: "chatterbox" } });
  assert.deepEqual(cbox.voice, { engine: "chatterbox" });
  const bridge = validateSkin({ id: "h", name: "H", version: "1", palette: {}, voice: { engine: "bridge", url: "http://127.0.0.1:8991", voice: "en_US-ryan-high" } });
  assert.deepEqual(bridge.voice, { engine: "bridge", url: "http://127.0.0.1:8991", voice: "en_US-ryan-high" });
  assert.throws(() => validateSkin({ id: "i", name: "I", version: "1", palette: {}, voice: { engine: "bridge", voice: "" } }, "i/skin.json"), /voice.voice must be a non-empty string/);
  assert.throws(() => validateSkin({ id: "g", name: "G", version: "1", palette: {}, voice: { engine: "megaphone" } }, "g/skin.json"), /voice.engine must be "say", "chatterbox" or "bridge"/);
});
