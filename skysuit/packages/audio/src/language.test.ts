import test from "node:test";
import assert from "node:assert/strict";
import { scriptLanguage, utteranceLanguage } from "./language.js";

test("scriptLanguage names Hebrew and the other non-Latin scripts", () => {
  // Hebrew over the suit mic
  assert.equal(scriptLanguage("אוקיי בוא ננסה אתם מבין אותי בעברית עכשיו"), "he");
  assert.equal(scriptLanguage("שלום, אתה יודע עברית?"), "he");
  assert.equal(scriptLanguage("Привет, как дела?"), "ru");
  assert.equal(scriptLanguage("Καλημέρα"), "el");
  assert.equal(scriptLanguage("こんにちは"), "ja");
  assert.equal(scriptLanguage("안녕하세요"), "ko");
  assert.equal(scriptLanguage("你好世界"), "zh");
  assert.equal(scriptLanguage("שלום hello"), "he"); // the script with the most letters wins
});

test("scriptLanguage leaves English and other Latin text untagged", () => {
  assert.equal(scriptLanguage("Yes, non-English incoming messages will show their language"), undefined);
  assert.equal(scriptLanguage(""), undefined);
  assert.equal(scriptLanguage("ok"), undefined);
  // one stray non-Latin letter is not a language
  assert.equal(scriptLanguage("ok ש"), undefined);
});

test("utteranceLanguage prefers the ASR's reported language, ignoring unknown/auto", () => {
  assert.equal(utteranceLanguage("שלום", "he"), "he");
  assert.equal(utteranceLanguage("שלום", "iw"), "he"); // Whisper's old Hebrew code
  assert.equal(utteranceLanguage("hello", "en"), "en");
  // a WhisperLiveKit REST door on auto-detect says "unknown" → fall back to the text's script
  assert.equal(utteranceLanguage("שלום", "unknown"), "he");
  assert.equal(utteranceLanguage("שלום", "auto"), "he");
  assert.equal(utteranceLanguage("hello", "unknown"), undefined);
});
