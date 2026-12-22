import type { AudioSourceKind } from "./audio.js";

/**
 * The ONE config file (floor 3 VARIABLES):
 * model+key · identity+skin · tools enabled · driver adapter · audio inputs ·
 * directories · triggers · limits · memory · permissions.
 *
 * Secrets are NEVER written here — a provider reads its key from the environment
 * (OPENROUTER_API_KEY, GEMINI_API_KEY, OPENAI_API_KEY, ANTHROPIC_API_KEY; the local
 * provider needs none).
 */
export type ProviderKind = "local" | "openrouter" | "gemini" | "openai" | "anthropic";

/** The turn engine that runs one utterance: `loop` is the built-in harness. */
export type AgentDriverKind = "loop" | "pi" | "codex" | "claude";

/** Claude Code CLI permission modes (agent.claude.permissionMode). */
export const CLAUDE_PERMISSION_MODES = [
  "acceptEdits",
  "auto",
  "bypassPermissions",
  "manual",
  "dontAsk",
  "plan",
] as const;

export type ClaudePermissionMode = (typeof CLAUDE_PERMISSION_MODES)[number];

export interface AgentDriverConfig {
  /** the turn engine: loop (the built-in AgentHarness — default) · pi · codex · claude */
  driver: AgentDriverKind;
  /** codex-specific settings (agent.driver = "codex") */
  codex?: {
    model?: string;
    /** the codex sandbox policy (default workspace-write) */
    sandbox?: "workspace-write" | "read-only" | "danger-full-access";
  };
  /** claude-specific settings (agent.driver = "claude") */
  claude?: {
    model?: string;
    /** default acceptEdits; bypassPermissions requires allowDanger: true */
    permissionMode?: ClaudePermissionMode;
    allowDanger?: boolean;
    /**
     * the CLI's own host-side built-in tools (Bash · Read · Write · Edit …; default true).
     * false ⇒ the CLI is started with `--tools ""`: only the skysuit (MCP) tools are offered,
     * so the agent acts on the screen instead of the host shell (a guest-only / on-screen take).
     */
    hostTools?: boolean;
  };
}

/**
 * The ASR backend the room listener runs (`yarn listen`): the local
 * `whisper-cli` binary + a ggml model, or any OpenAI-compatible
 * `/v1/audio/transcriptions` endpoint (e.g. WhisperLiveKit on :8001).
 */
export interface AudioAsrConfig {
  engine: "whisper-cli" | "endpoint";
  /** WhisperCliAsr: path to a ggml whisper model (e.g. ggml-small.en.bin) */
  modelPath?: string;
  /** WhisperCliAsr: the binary (default: whisper-cli on PATH) */
  binary?: string;
  /** WhisperCliAsr: threads */
  threads?: number;
  /** OpenAiCompatibleAsr: the /v1/audio/transcriptions URL */
  url?: string;
  /** OpenAiCompatibleAsr: the model name */
  model?: string;
  /** spoken language, when known (whisper auto-detects otherwise) */
  language?: string;
  /**
   * the spoken languages the listener accepts (ISO 639-1, e.g. ["en", "he"]).
   * Absent/empty ⇒ no constraint — whisper's own `-l` as configured. One ⇒ passed
   * to `-l` directly; several ⇒ auto-detect (`-l auto -oj`) and a detected
   * language outside the set is re-transcribed in an allowed one.
   */
  languages?: string[];
}

/** A locally installed Piper voice (`yarn skysuit audio install …`). */
export interface AudioTtsVoiceConfig {
  /** the voice id (the .onnx basename, e.g. en_US-amy-medium) */
  id: string;
  /** the .onnx model, relative to the repo root when installed by the CLI */
  path: string;
  /** the .onnx.json beside it */
  config?: string;
}

/**
 * The local TTS backend the app speaks with once audio models are installed
 * (`skysuit audio install` writes this): Piper voices on disk.
 */
export interface AudioTtsConfig {
  engine: "piper";
  voices: AudioTtsVoiceConfig[];
}

export interface SkysuitConfig {
  /** which preset filled the defaults this config extends */
  preset?: ProviderKind | "custom";
  model: {
    provider: string;
    model: string;
    /** for the local preset: an OpenAI-compatible base URL */
    baseUrl?: string;
    /** the model sees images: `screen.screenshot` hands the loop the png (default false) */
    vision?: boolean;
    /** OpenAI-compatible `reasoning_effort` pass-through (e.g. "none" turns a thinking model's reasoning off) */
    reasoningEffort?: string;
    /** shrink the screenshot image to this max width (px) before the model sees it — vision tokens fall with pixels */
    screenshotMaxWidth?: number;
  };
  identity: {
    name: string;
    persona?: string;
    skin: string;
    /** the agent's own skin id (default "default") */
    agentSkin?: string;
    /** TTS pronunciation aliases applied on word boundaries: { written, spoken } */
    pronunciations?: Array<{ written: string; spoken: string }>;
  };
  tools: {
    enabled: string[];
  };
  /**
   * Plugin loading policy: a plugin's module is IMPORTED (and its top-level code
   * runs) only when its manifest id is listed here. Every other plugin in
   * <directories.plugins> and ~/.skysuit/plugins is discovered by manifest only —
   * never executed. Absent (old config) ⇒ the preset default: the plugins this
   * tree ships and runs (camera-mac · screen-mac).
   */
  plugins?: {
    enabled: string[];
  };
  driver: {
    adapter: string;
    options?: Record<string, unknown>;
  };
  /** the turn engine (optional — absent means `loop`, today's behaviour) */
  agent?: AgentDriverConfig;
  audio: {
    inputs: AudioSourceKind[];
    diarization: boolean;
    /** the ASR backend `yarn listen` runs (default: the local WhisperLiveKit endpoint) */
    asr?: AudioAsrConfig;
    /** the local TTS voices installed by `skysuit audio install` */
    tts?: AudioTtsConfig;
  };
  directories: {
    data: string;
    plugins: string;
    skins: string;
  };
  triggers: {
    tickMs: number;
    wakeOnSpeak: boolean;
  };
  limits: {
    maxTurnsPerWake: number;
    contextBudgetChars: number;
  };
  memory: {
    file: string;
    capChars: number;
  };
  /**
   * The safety posture: the harness pauses this many
   * milliseconds before an action flagged `risky` (a click, a keystroke, typed text)
   * so the user can STOP (Escape twice) first. 0 turns the pause off.
   */
  safety: {
    pauseBeforeRiskyMs: number;
  };
  permissions: {
    screenCapture: boolean;
    accessibility: boolean;
    microphone: boolean;
    input: boolean;
  };
}
