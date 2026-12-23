import { execFileSync } from "node:child_process";
import { randomUUID } from "node:crypto";
import { readFileSync } from "node:fs";
import { dirname, resolve } from "node:path";
import type {
  AgentConfig,
  AgentDriverKind,
  AgentTool,
  Annotation,
  ModelProvider,
  ScreenDriver,
  SettleRecord,
  SkysuitConfig,
} from "@skysuit/contracts";
import { CONFIG_FILENAME, loadConfig, userPluginsDir, withAgentKey, withApiKeys } from "@skysuit/config";
import { createProvider, ModelRegistry, type ProviderEnv } from "@skysuit/models";
import {
  AgentHarness,
  AgentState,
  ClaudeDriver,
  CodexDriver,
  createBuiltinTools,
  loopWireImpls,
  skysuitMcpServer,
  StatusFeed,
  StopSignal,
  systemClock,
  ToolRegistry,
  type AgentRecord,
  type Clock,
  type DriverApproval,
  type ToolImpls,
} from "@skysuit/agent";
import { DriverRegistry } from "@skysuit/drivers";
import { hostImpls } from "./impls.js";
import { resolveSkinVoice } from "./skin-voice.js";

/**
 * THE HOST: puts the parts together so one utterance runs
 * end to end on this Mac —
 *
 *   utterance → config preset → model provider → dated state → built-in tools
 *   (see · act · draw · speak · remember · hand off, the driver behind them) →
 *   AgentHarness.wake → journal.
 *
 * What the host DOES: loads `config/skysuit.config.json` (else the local
 * preset), builds the provider (local Ollama / OpenRouter / Gemini, or a model
 * plugin), the dated `AgentState` journal + capped memory, the driver adapter
 * and the tools, then hands them to `AgentHarness`.
 *
 * What the host does NOT decide: the app process shape (in-process vs sidecar
 * is still an open question) — this is the seam both a CLI turn and the Mac
 * app's in-process host call.
 */

export interface HostOptions {
  /** repo root: config/, data/, plugins/ are resolved relative to it (default cwd) */
  root?: string;
  /** explicit config file (default <root>/config/skysuit.config.json) */
  configPath?: string;
  /** env for provider keys (default process.env — keys never live in the config) */
  env?: ProviderEnv;
  /** fetch used by the providers (tests inject one) */
  fetch?: typeof fetch;
  /** a pre-built model provider; when absent the config's `model` block builds one */
  provider?: ModelProvider;
  /** the clock: injected at every wake, and dates every journal entry */
  clock?: Clock;
  /** a pre-built driver; when absent the configured adapter is loaded from plugins/ */
  driver?: ScreenDriver;
  /** host impl overrides (the Mac app's in-process host supplies its own) */
  impls?: Partial<ToolImpls>;
  /** called for every annotation the agent draws */
  onAnnotation?: (annotation: Annotation) => void;
  /** scan <root>/<directories.plugins> for driver · model · tool plugins (default true) */
  loadPlugins?: boolean;
  /** override config.agent.driver for THIS host (`yarn turn --driver <kind>`, `skysuit agent send --driver`) */
  agentDriver?: AgentDriverKind;
  /** a Skysuit.app wire socket for the built-in loop's see/act tools (default: SKYSUIT_WIRE_SOCKET env) */
  wireSocket?: string;
}

export interface Host {
  root: string;
  config: SkysuitConfig;
  /** where the config came from: the preset alone, or a file */
  configSource: "preset" | "file";
  configPath: string | null;
  agent: AgentConfig;
  /** the turn engine selected by config.agent.driver (default "loop") */
  driverKind: AgentDriverKind;
  state: AgentState;
  provider: ModelProvider;
  driver: ScreenDriver;
  tools: AgentTool[];
  /** the pending approval cards of the active provider-CLI driver (claude · codex), oldest first */
  approvals(): DriverApproval[];
  /** answer one pending approval card; false when no CLI driver is live or the card is gone */
  approve(id: string, accept: boolean, always?: boolean): Promise<boolean>;
  /** the live status feed the suit's bubble reads (<data>/status.json) */
  statusFeed: StatusFeed;
  /** the always-on STOP signal (<data>/stop.json) */
  stopSignal: StopSignal;
  harness: AgentHarness;
  /** ONE wake: utterance → context → model → action, journaled; returns the settle record */
  turn(utterance?: string): Promise<SettleRecord>;
  /** the session journal written so far (newest last) */
  journal(): AgentRecord[];
  /** close a provider CLI child (the codex or claude driver), when one was spawned */
  close(): Promise<void>;
}

function agentConfigFrom(config: SkysuitConfig): AgentConfig {
  return {
    name: config.identity.name,
    ...(config.identity.persona !== undefined ? { persona: config.identity.persona } : {}),
    skin: config.identity.skin,
    limits: {
      maxTurnsPerWake: config.limits.maxTurnsPerWake,
      contextBudgetChars: config.limits.contextBudgetChars,
    },
    memory: { capChars: config.memory.capChars },
  };
}

export async function createHost(options: HostOptions = {}): Promise<Host> {
  const root = resolve(options.root ?? process.cwd());
  const loaded = loadConfig(options.configPath ?? resolve(root, "config", CONFIG_FILENAME));
  const config = loaded.config;
  const clock = options.clock ?? systemClock;

  // AgentState keeps memory.md inside its dir; config.memory.file is where the
  // config says that memory lives, so the state dir is that file's directory.
  const stateDir = dirname(resolve(root, config.memory.file));
  const state = new AgentState({ dir: stateDir, clock, memoryCapChars: config.memory.capChars });

  const pluginsDir = resolve(root, config.directories.plugins);
  // the user's own plugins (~/.skysuit/plugins) load beside the repo's, last
  const userPlugins = userPluginsDir();
  const pluginDirs = [pluginsDir, userPlugins];
  const loadPlugins = options.loadPlugins !== false;

  // ONLY the configured, explicitly enabled plugin ids may be imported (their
  // top-level code runs on load): every other manifest in the plugin dirs is
  // discovered by manifest alone and never executed.
  const enabledPlugins = Array.isArray(config.plugins?.enabled) ? config.plugins.enabled : [];
  const modelPlugins = new ModelRegistry();
  if (loadPlugins) for (const dir of pluginDirs) await modelPlugins.loadDir(dir, { enabled: enabledPlugins });
  // the env for provider keys: the caller's override, else process.env with the
  // Mac app Settings pane's <data>/api-keys.json underneath (an env var wins),
  // and the ACTIVE agent's own custom key on top — the most specific key wins for the agent it was given to
  const dataDir = resolve(root, config.directories.data);
  const providerEnv = withAgentKey(withApiKeys(process.env, dataDir), dataDir, config.model.provider);
  const provider =
    options.provider ?? createProvider(config.model, options.env ?? providerEnv, options.fetch, modelPlugins);

  let driver = options.driver;
  if (!driver) {
    const drivers = new DriverRegistry();
    if (loadPlugins) for (const dir of pluginDirs) await drivers.loadDir(dir, { enabled: enabledPlugins });
    driver = drivers.require(config.driver.adapter);
  }

  const toolPlugins = new ToolRegistry();
  // tool plugins that can hand a model pixels (camera.look) gate on the same
  // model.vision switch the screenshot seam uses — one gate, one meaning.
  if (loadPlugins)
    for (const dir of pluginDirs)
      await toolPlugins.loadDir(dir, { enabled: enabledPlugins, vision: config.model.vision === true });
  // the active skin's voice: `voice.speak` speaks in it
  const skinVoice = resolveSkinVoice(root, config);
  const defaults = hostImpls({
    driver,
    state,
    now: () => clock.now(),
    ...(skinVoice ? { voice: skinVoice } : {}),
    ...(config.model.vision === true ? { screenshotImage: true } : {}),
  });
  // A wire-backed loop (SKYSUIT_WIRE_SOCKET, e.g. a guest VM tunnel): the
  // loop's see/act tools call a Skysuit.app's wire instead of the local driver
  // plugin — guest-only screenshots. SKYSUIT_WIRE_FILE_SCRIPT reads a guest
  // screenshot path over `<script> cat <path>` (e.g. guest-ssh.sh).
  const wireSocket = options.wireSocket ?? process.env.SKYSUIT_WIRE_SOCKET;
  const fileScript = process.env.SKYSUIT_WIRE_FILE_SCRIPT;
  const wire =
    wireSocket && !options.impls?.screenshot
      ? loopWireImpls({
          socketPath: wireSocket,
          state,
          image: config.model.vision === true,
          ...(config.model.screenshotMaxWidth ? { imageMaxWidth: config.model.screenshotMaxWidth } : {}),
          ...(fileScript
            ? {
                readFile: (path: string) =>
                  execFileSync(fileScript, ["cat", path], { maxBuffer: 64 * 1024 * 1024 }),
              }
            : {}),
        })
      : undefined;
  const impls: ToolImpls = { ...defaults, ...(wire ?? {}), ...options.impls };
  toolPlugins.register(...createBuiltinTools(impls));
  const tools = toolPlugins.select(config.tools.enabled);

  const agent = agentConfigFrom(config);

  // The suit's own UI seam: the live status feed the
  // bubble + skin read, and the always-on STOP signal (Escape twice / STOP
  // button / `skysuit --stop`) the harness checks between steps.
  const statusFeed = new StatusFeed({ file: resolve(stateDir, "status.json"), clock });
  const stopSignal = new StopSignal(resolve(stateDir, "stop.json"));

  const harness = new AgentHarness({
    agent,
    state,
    provider,
    tools,
    clock,
    status: statusFeed,
    stop: stopSignal,
    pauseBeforeRiskyMs: config.safety?.pauseBeforeRiskyMs ?? 0,
    ...(options.onAnnotation ? { onAnnotation: options.onAnnotation } : {}),
  });

  // THE TURN ENGINE: config.agent.driver picks loop (default)
  // or a provider CLI driver. `driver.adapter` stays the ScreenDriver — never overloaded.
  // The CLI's --driver overrides it for one invocation (the CLI agent send).
  const driverKind: AgentDriverKind = options.agentDriver ?? config.agent?.driver ?? "loop";
  let codex: CodexDriver | null = null;
  let claude: ClaudeDriver | null = null;
  /** what the live claude driver was built with: the agent shell switch at spawn time */
  let claudeShell: boolean | null = null;
  const identity = [config.identity.persona].filter(Boolean).join(" ");

  /**
   * The active agent's shell switch, set by "Allow always" on the approval card
   * (`<data>/agents.json` → the active record's `shellAccess`). ON ⇒ the claude CLI runs
   * with permissions bypassed (no more cards); OFF/absent ⇒ every shell command asks.
   */
  function agentShellAccess(): boolean {
    try {
      const raw = JSON.parse(readFileSync(resolve(stateDir, "agents.json"), "utf8")) as {
        active?: string | null;
        agents?: Array<{ id?: string; shellAccess?: boolean }>;
      };
      const active = (raw.agents ?? []).find((agent) => agent.id === raw.active);
      return active?.shellAccess === true;
    } catch {
      return false;
    }
  }

  /** One turn through a provider-CLI driver (codex · claude): journal wake → send → idle → settle. */
  async function providerTurn(turnDriver: CodexDriver | ClaudeDriver, utterance: string | undefined): Promise<SettleRecord> {
    const t0 = Date.now();
    const text = utterance ?? "";
    state.append({ kind: "wake", utterance: utterance ?? null });
    if (text) state.append({ kind: "utterance", chars: text.length });
    await turnDriver.send(text, randomUUID());
    await turnDriver.waitForIdle(10 * 60_000);
    const reply = turnDriver.lastReply();
    const error = turnDriver.currentState().error;
    if (!reply && error) throw new Error(error);
    const toolCalls = turnDriver
      .itemsSnapshot()
      .filter((item) => item.role === "tool" && item.text.trim())
      .map((item) => ({ name: item.text.split("\n")[0]!.trim().slice(0, 80), args: {} }));
    const settle: SettleRecord = {
      at: clock.now().toISOString(),
      utterance: text,
      ...(reply !== undefined ? { reply } : {}),
      annotations: [],
      toolCalls,
      stopRequested: false,
      elapsedMs: Date.now() - t0,
    };
    state.append({ kind: "settle", reply: reply ?? null, toolCalls: toolCalls.length });
    return settle;
  }

  async function codexTurn(utterance: string | undefined): Promise<SettleRecord> {
    if (!codex) {
      const codexConfig = config.agent?.codex ?? {};
      codex = new CodexDriver({
        cwd: root,
        instructions: identity,
        ...(codexConfig.model ? { model: codexConfig.model } : {}),
        ...(codexConfig.sandbox ? { sandbox: codexConfig.sandbox } : {}),
        // the suit's own tools over the MCP bridge (observe/act/
        // draw/say on the wire — never the seat). The child speaks the wire at
        // <root>/<directories.data>/wire.sock, a socket the built-in agent uses too.
        mcpServers: {
          skysuit: skysuitMcpServer({
            root,
            stateDir,
            memoryCapChars: config.memory.capChars,
            ...(config.model.screenshotMaxWidth ? { imageMaxWidth: config.model.screenshotMaxWidth } : {}),
            // the MCP bridge serves (and codex auto-approves) only the tool families
            // the operator enabled — same policy as the built-in loop
            enabledFamilies: config.tools.enabled,
          }),
        },
        stateFile: resolve(stateDir, "codex-thread.json"),
        journal: (entry) => state.append(entry),
        now: () => clock.now().toISOString(),
      });
    }
    return providerTurn(codex, utterance);
  }

  async function claudeTurn(utterance: string | undefined): Promise<SettleRecord> {
    // the agent shell switch ("Allow always" on the approval card): ON ⇒ the CLI runs with
    // permissions bypassed — no cards; a flip rebuilds the driver on the next turn (the
    // already-spawned CLI keeps its own flags).
    const shell = agentShellAccess();
    if (claude && claudeShell !== shell) {
      await claude.close();
      claude = null;
    }
    if (!claude) {
      const claudeConfig = config.agent?.claude ?? {};
      const mcp = skysuitMcpServer({
        root,
        stateDir,
        memoryCapChars: config.memory.capChars,
        ...(config.model.screenshotMaxWidth ? { imageMaxWidth: config.model.screenshotMaxWidth } : {}),
        enabledFamilies: config.tools.enabled,
      });
      claude = new ClaudeDriver({
        cwd: root,
        instructions: identity,
        ...(claudeConfig.model ? { model: claudeConfig.model } : {}),
        ...(shell
          ? { permissionMode: "bypassPermissions" as const, allowDanger: true }
          : {
              ...(claudeConfig.permissionMode ? { permissionMode: claudeConfig.permissionMode } : {}),
              ...(claudeConfig.allowDanger !== undefined ? { allowDanger: claudeConfig.allowDanger } : {}),
            }),
        ...(claudeConfig.hostTools !== undefined ? { hostTools: claudeConfig.hostTools } : {}),
        enabledFamilies: config.tools.enabled,
        // the same skysuit MCP bridge as codex, plus the approval
        // door socket the driver opens for the CLI's permission-prompt tool.
        mcpServer: { command: mcp.command, args: mcp.args },
        stateFile: resolve(stateDir, "claude-session.json"),
        journal: (entry) => state.append(entry),
        now: () => clock.now().toISOString(),
      });
      claudeShell = shell;
      // "Allow always" flips the switch during a live turn: the running CLI child still asks for
      // every command, so while the switch is on any card it raises is approved as it comes.
      const live = claude;
      live.onState((driverState) => {
        if (!driverState.approvals.length || !agentShellAccess()) return;
        for (const card of driverState.approvals) void live.approve(card.id, true).catch(() => {});
      });
    }
    return providerTurn(claude, utterance);
  }

  return {
    root,
    config,
    configSource: loaded.source,
    configPath: loaded.path,
    agent,
    driverKind,
    state,
    provider,
    driver,
    tools,
    statusFeed,
    stopSignal,
    harness,
    approvals: () => (claude ?? codex)?.currentState().approvals ?? [],
    approve: async (id, accept, always) => {
      const active = claude ?? codex;
      if (!active?.approve) return false;
      try {
        await active.approve(id, accept, always);
        return true;
      } catch {
        return false;
      }
    },
    turn: (utterance) =>
      driverKind === "codex"
        ? codexTurn(utterance)
        : driverKind === "claude"
          ? claudeTurn(utterance)
          : harness.wake(utterance),
    journal: () => state.entries(),
    close: async () => {
      if (codex) await codex.close();
      if (claude) await claude.close();
      wire?.close();
      // a stateful provider (gemini-live: an open Live Interactions socket + keepalive) releases here
      const providerClose = (provider as { close?: () => void | Promise<void> }).close;
      if (typeof providerClose === "function") await providerClose.call(provider);
    },
  };
}
