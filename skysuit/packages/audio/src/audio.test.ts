import test from "node:test";
import assert from "node:assert/strict";
import { NullAudioCapture, describeAudioSetup } from "./index.js";

test("NullAudioCapture refuses by name; describeAudioSetup reads the config", async () => {
  const cap = new NullAudioCapture();
  assert.deepEqual(await cap.available(), []);
  await assert.rejects(() => cap.start(), /audio capture is not wired yet/);
  assert.equal(describeAudioSetup(["microphone", "system", "media"], true), "microphone + system + media · diarization on");
});
