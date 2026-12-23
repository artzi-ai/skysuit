import type { AudioCapture, AudioChunk, AudioSource, Diarizer, SpeakerSegment } from "@skysuit/contracts";

/**
 * Multiparty audio: microphone + system audio + media, with voice
 * separation/diarization in v1.
 *
 * The capture backend (ScreenCaptureKit / CoreAudio, supplied by the Mac app)
 * implements `AudioCapture`; the rest of the loop lives here:
 *   - ASR engines: `WhisperCliAsr` (local whisper.cpp) · `OpenAiCompatibleAsr`
 *     (/v1/audio/transcriptions — WhisperLiveKit :8001 or any compatible door)
 *   - `TranscriptStore` — dated JSONL entries, one file per local day
 *   - `RoomListener` — capture → utterance buffer → ASR → dated transcript entry
 */
export class NullAudioCapture implements AudioCapture {
  async available(): Promise<AudioSource[]> {
    return [];
  }

  async start(): Promise<never> {
    throw new Error("audio capture is not wired yet — the Mac app supplies the ScreenCaptureKit/CoreAudio implementation");
  }
}

export class NullDiarizer implements Diarizer {
  readonly id = "null";

  async feed(_chunk: AudioChunk): Promise<SpeakerSegment[]> {
    return [];
  }
}

export function describeAudioSetup(inputs: readonly string[], diarization: boolean): string {
  return `${inputs.join(" + ")}${diarization ? " · diarization on" : " · diarization off"}`;
}

export * from "./wav.js";
export * from "./asr.js";
export * from "./transcript.js";
export * from "./live.js";
export * from "./level.js";
export * from "./address.js";
export * from "./room.js";
export * from "./spool.js";
export * from "./echo.js";
export * from "./events.js";
export * from "./language.js";
export * from "./voiceprint.js";
