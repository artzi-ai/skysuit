/**
 * CHILD ENVIRONMENT SCRUB.
 *
 * A provider CLI (codex · claude) or a coding shell must never inherit the keys
 * the host was launched with (OPENROUTER_API_KEY, GEMINI_API_KEY, a Telegram
 * token, a database URL with credentials in it). Filtering is by credential
 * NAME — a fixed allowlist would drop the tool-specific settings a CLI needs.
 */

export const AGENT_ENV_ALLOW = [
  // process basics
  "PATH",
  "HOME",
  "USER",
  "LOGNAME",
  "SHELL",
  "TMPDIR",
  "TMP",
  "TEMP",
  "TZ",
  "LANG",
  "LANGUAGE",
  "TERM",
  "COLORTERM",
  "NO_COLOR",
  "PWD",
  "OLDPWD",
  "SHLVL",
  // locales
  "LC_ALL",
  "LC_CTYPE",
  "LC_MESSAGES",
  "LC_COLLATE",
  "LC_MONETARY",
  "LC_NUMERIC",
  "LC_TIME",
  // runtimes
  "NODE_OPTIONS",
  "NODE_ENV",
  "NODE_PATH",
  "PYTHONPATH",
  "VIRTUAL_ENV",
  "GEM_HOME",
  "GEM_PATH",
  "CARGO_HOME",
  "RUSTUP_HOME",
  "JAVA_HOME",
  "GOPATH",
  "GOFLAGS",
  // SSH, XDG and editor settings
  "SSH_AUTH_SOCK",
  "SSH_AGENT_PID",
  "GIT_SSH_COMMAND",
  "GIT_TERMINAL_PROMPT",
  "XDG_CONFIG_HOME",
  "XDG_CACHE_HOME",
  "XDG_DATA_HOME",
  "XDG_RUNTIME_DIR",
  "EDITOR",
  "VISUAL",
  "PAGER",
  // proxy settings
  "HTTP_PROXY",
  "HTTPS_PROXY",
  "NO_PROXY",
  "ALL_PROXY",
  "http_proxy",
  "https_proxy",
  "no_proxy",
  "all_proxy",
] as const;

/** Internal bridge/seam variables a child must never see. */
export const AGENT_ENV_DENY_PREFIXES = ["SKYSUIT_BRIDGE_"] as const;

// Segment boundaries distinguish API_KEY from names such as KEYBOARD.
const SECRET_SEGMENT =
  /(?:^|_)(?:TOKEN|TOKENS|SECRET|SECRETS|PASSWORD|PASSWD|PASSPHRASE|API_?KEY|KEY|KEYS|CREDENTIAL|CREDENTIALS|AUTH|AUTHORIZATION|COOKIE|COOKIES|SIGNING|PRIVATE_?KEY|SESSION_?KEY|SESSION_?SECRET|SEED|SEED_CODE|SEED_PHRASE|SALT|OTP|PIN)(?:_|$)/i;

// A connection URL can contain credentials even when its name has no credential segment.
const CONNECTION_NAME = /(?:^|_)(?:URL|URI|DSN|CONNECTION_STRING)$/i;
const URL_WITH_CREDENTIALS = /^[a-z][a-z0-9+.-]*:\/\/[^/@\s]+@/i;

export interface AgentEnvOptions {
  /** Defaults to `process.env`. */
  source?: NodeJS.ProcessEnv;
  /** Explicit exceptions supplement the names in SKYSUIT_AGENT_ENV_ALLOW. */
  allow?: readonly string[];
}

export interface AgentEnvResult {
  env: Record<string, string>;
  /** Logs can report the withheld names without exposing their values. */
  withheld: string[];
}

function optedIn(source: NodeJS.ProcessEnv): string[] {
  return (source.SKYSUIT_AGENT_ENV_ALLOW ?? "")
    .split(",")
    .map((name) => name.trim())
    .filter(Boolean);
}

export function isSecretEnvEntry(
  name: string,
  value: string,
  allow: readonly string[] = [],
): boolean {
  // Explicit exceptions take precedence even for bridge credentials.
  if (allow.includes(name)) return false;
  if (AGENT_ENV_DENY_PREFIXES.some((prefix) => name.startsWith(prefix))) return true;
  if ((AGENT_ENV_ALLOW as readonly string[]).includes(name)) return false;
  if (SECRET_SEGMENT.test(name)) return true;
  if (CONNECTION_NAME.test(name) && URL_WITH_CREDENTIALS.test(value)) return true;
  return false;
}

/** Each caller can extend its child environment without mutating the source. */
export function agentChildEnv(options: AgentEnvOptions = {}): AgentEnvResult {
  const source = options.source ?? process.env;
  const allow = [...optedIn(source), ...(options.allow ?? [])];
  const env: Record<string, string> = {};
  const withheld: string[] = [];
  for (const [name, value] of Object.entries(source)) {
    if (value === undefined || value === "") continue;
    if (isSecretEnvEntry(name, value, allow)) {
      withheld.push(name);
      continue;
    }
    env[name] = value;
  }
  withheld.sort();
  return { env, withheld };
}

export interface ShellExecution {
  command: string;
  cwd: string;
  env: Record<string, string>;
  inheritEnv: boolean;
}

// Shell environment inheritance would restore credentials removed by the filter.
export function prepareAgentShell(
  execution: ShellExecution,
  options: AgentEnvOptions = {},
): void {
  const { env } = agentChildEnv(options);
  execution.env = { ...env, ...execution.env };
  execution.inheritEnv = false;
}
