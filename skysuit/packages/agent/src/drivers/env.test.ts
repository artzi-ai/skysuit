import test from "node:test";
import assert from "node:assert/strict";
import { tmpdir } from "node:os";
import {
  AGENT_ENV_ALLOW,
  agentChildEnv,
  isSecretEnvEntry,
  prepareAgentShell,
  type ShellExecution,
} from "./env.js";

const SYNTHETIC_SECRETS: Record<string, string> = {
  SKYSUIT_SYNTH_TOKEN: "synthetic-token-value-s07",
  SKYSUIT_SYNTH_API_KEY: "synthetic-api-key-value-s07",
  SKYSUIT_SYNTH_SECRET: "synthetic-secret-value-s07",
  DREAME_PASSWORD: "synthetic-password-value-s07",
  TELEGRAM_TOKEN: "synthetic-telegram-value-s07",
  AGENTS_TELEGRAM_BOT_TOKEN: "synthetic-agents-telegram-value-s07",
  OPENROUTER_API_KEY: "synthetic-openrouter-value-s07",
  SKYSUIT_BRIDGE_TOKEN: "synthetic-bridge-token-value-s07",
  SKYSUIT_BRIDGE_URL: "http://127.0.0.1:1",
  SKYSUIT_SEED_CODE: "synthetic-seed-value-s07",
  AWS_SECRET_ACCESS_KEY: "synthetic-aws-secret-value-s07",
  GITHUB_TOKEN: "synthetic-github-value-s07",
  NPM_TOKEN: "synthetic-npm-value-s07",
  DATABASE_URL: "postgres://skysuit:synthetic-db-password@db.internal:5432/skysuit",
};

// Account and profile names identify credentials without containing them.
const IDENTIFIERS_THAT_PASS: Record<string, string> = {
  DREAME_ACCOUNT: "synthetic-account-value-s07",
  AWS_PROFILE: "synthetic-profile",
  GITHUB_ACTOR: "synthetic-actor",
};

const SURVIVORS: Record<string, string> = {
  PATH: process.env.PATH ?? "/usr/bin:/bin",
  HOME: tmpdir(),
  SHELL: "/bin/bash",
  TMPDIR: tmpdir(),
  LANG: "en_US.UTF-8",
  SSH_AUTH_SOCK: "/tmp/synthetic-agent-sock",
  HTTPS_PROXY: "http://proxy.internal:3128",
  HARMLESS_URL: "https://example.com/skysuit",
  SKYSUIT_WORKSPACE_DIR: "/tmp/synthetic-workspace",
  KEYBOARD_LAYOUT: "us",
};

function syntheticSource(extra: Record<string, string> = {}): NodeJS.ProcessEnv {
  return { ...SYNTHETIC_SECRETS, ...IDENTIFIERS_THAT_PASS, ...SURVIVORS, ...extra };
}

test("credentials never reach a child; runtime settings do", () => {
  const { env, withheld } = agentChildEnv({ source: syntheticSource() });

  for (const [name, value] of Object.entries(SYNTHETIC_SECRETS)) {
    assert.equal(env[name], undefined, `${name} leaked into the child environment`);
    if (value.startsWith("http") || value.includes("@")) {
      assert.ok(!Object.values(env).includes(value), `${name}'s value leaked under another name`);
    }
  }
  const secretValues = Object.values(SYNTHETIC_SECRETS);
  assert.ok(!Object.values(env).some((value) => secretValues.includes(value)), "a synthetic secret value leaked under another name");

  for (const [name, value] of Object.entries(IDENTIFIERS_THAT_PASS)) assert.equal(env[name], value, name);
  for (const [name, value] of Object.entries(SURVIVORS)) assert.equal(env[name], value, `${name} was dropped`);

  // Logging a withheld value would expose the credential.
  assert.ok(withheld.includes("OPENROUTER_API_KEY"));
  assert.ok(withheld.includes("DREAME_PASSWORD"));
  assert.ok(!withheld.includes("KEYBOARD_LAYOUT")); // not a `KEY` segment
});

test("name-shape rule: segments, not substrings", () => {
  const cases: Array<[string, boolean]> = [
    ["OPENROUTER_API_KEY", true],
    ["SOME_APIKEY", true],
    ["GITHUB_TOKEN", true],
    ["TELEGRAM_BOT_TOKEN", true],
    ["KEYBOARD_LAYOUT", false],
    ["MONKEY", false],
    ["SECRET_SAUCE", true],
    ["PASSWORD_HINT", true],
    ["AUTH", true],
    ["SSH_AUTH_SOCK", false], // the runtime allowlist includes the SSH agent socket
    ["PATH", false],
    ["SKYSUIT_BRIDGE_TOKEN", true],
    ["SKYSUIT_BRIDGE_URL", true],
    ["DATABASE_URL", false],
  ];
  for (const [name, secret] of cases) assert.equal(isSecretEnvEntry(name, "x"), secret, name);
  // Connection URLs can embed credentials in the value.
  assert.equal(isSecretEnvEntry("DATABASE_URL", "postgres://u:p@h/db"), true);
  assert.equal(isSecretEnvEntry("DATABASE_URL", "postgres://h/db"), false);
  assert.equal(isSecretEnvEntry("REDIS_URL", "redis://:tok@h:6379"), true);
});

test("an explicitly allowed credential is passed, and only that one", () => {
  const source = syntheticSource({ SKYSUIT_AGENT_ENV_ALLOW: "SKYSUIT_SYNTH_TOKEN" });
  const { env } = agentChildEnv({ source, allow: ["OPENROUTER_API_KEY"] });
  assert.equal(env.SKYSUIT_SYNTH_TOKEN, SYNTHETIC_SECRETS.SKYSUIT_SYNTH_TOKEN); // operator opt-in (SKYSUIT_AGENT_ENV_ALLOW)
  assert.equal(env.OPENROUTER_API_KEY, SYNTHETIC_SECRETS.OPENROUTER_API_KEY); // code opt-in
  assert.equal(env.HARMLESS_URL, SURVIVORS.HARMLESS_URL); // a URL without credentials passes without an explicit allowance
  assert.equal(env.DREAME_PASSWORD, undefined);
});

test("the shell prepare hook turns inheritance off and installs the decided set", () => {
  const execution: ShellExecution = { command: "env", cwd: tmpdir(), env: {}, inheritEnv: true };
  prepareAgentShell(execution, { source: syntheticSource() });
  assert.equal(execution.inheritEnv, false, "inheritance must be off — a merged process.env defeats the allowlist");
  assert.equal(execution.env.OPENROUTER_API_KEY, undefined);
  assert.equal(execution.env.PATH, SURVIVORS.PATH);

  // The harness supplies per-command variables through the caller environment.
  const withCallerEnv: ShellExecution = { command: "env", cwd: tmpdir(), env: { EXTRA: "1" }, inheritEnv: true };
  prepareAgentShell(withCallerEnv, { source: syntheticSource() });
  assert.equal(withCallerEnv.env.EXTRA, "1");
  assert.equal(withCallerEnv.env.DREAME_PASSWORD, undefined);
});

test("the ssh-agent socket and proxy settings survive — a sandbox that cannot push is not the goal", () => {
  const { env } = agentChildEnv({ source: syntheticSource() });
  assert.equal(env.SSH_AUTH_SOCK, SURVIVORS.SSH_AUTH_SOCK);
  assert.equal(env.HTTPS_PROXY, SURVIVORS.HTTPS_PROXY);
  for (const name of AGENT_ENV_ALLOW) assert.ok(!isSecretEnvEntry(name, "x"), `${name} must be allowed`);
});
