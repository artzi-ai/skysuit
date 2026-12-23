import Foundation

/// A per-agent custom API key. Kept in `<data>/agent-keys.json` (owner-only, 0600), keyed by the roster agent id —
/// never in `agents.json` and never in `api-keys.json`:
///
///   - the system key (`api-keys.json` / the environment) is never overwritten,
///   - removing an agent's custom key returns that agent to the system key unchanged,
///   - the entry records its KIND beside the value, so a later provider switch on an agent
///     (OpenRouter → Gemini) can never hand its old OpenRouter key to Gemini.
///
/// The host reads the same file for the ACTIVE agent on top of the system key:
/// `skysuit/packages/config/src/keys.ts` `withAgentKey`.
struct AgentKeyEntry: Codable, Equatable {
  /// The `ApiKeyKind` raw value this value is for (`OPENROUTER_API_KEY` | `GEMINI_API_KEY` | `OPENAI_API_KEY` | `ANTHROPIC_API_KEY`).
  var kind: String
  var key: String
}

enum AgentKeyStore {
  static let fileName = "agent-keys.json"

  static func fileURL(in dir: URL) -> URL { dir.appendingPathComponent(fileName) }

  static func load(in dir: URL) -> [String: AgentKeyEntry] {
    guard let data = try? Data(contentsOf: fileURL(in: dir)),
      let obj = try? JSONDecoder().decode([String: AgentKeyEntry].self, from: data)
    else { return [:] }
    var out: [String: AgentKeyEntry] = [:]
    for (id, entry) in obj {
      let trimmed = entry.key.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !trimmed.isEmpty,
        ApiKeyKind(rawValue: entry.kind) != nil
      else { continue }
      out[id] = AgentKeyEntry(kind: entry.kind, key: trimmed)
    }
    return out
  }

  static func entry(for agentId: String, in dir: URL) -> AgentKeyEntry? {
    load(in: dir)[agentId]
  }

  static func key(for agentId: String, in dir: URL) -> String? {
    entry(for: agentId, in: dir)?.key
  }

  /// Save a custom key for one agent. A blank key is refused (nothing is written).
  @discardableResult
  static func set(_ kind: ApiKeyKind, value: String, for agentId: String, in dir: URL) -> Bool {
    let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty, !agentId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
      return false
    }
    var keys = load(in: dir)
    keys[agentId] = AgentKeyEntry(kind: kind.rawValue, key: trimmed)
    return write(keys, in: dir)
  }

  /// Drop an agent's custom key (the agent falls back to the system key).
  @discardableResult
  static func remove(for agentId: String, in dir: URL) -> Bool {
    var keys = load(in: dir)
    guard keys.removeValue(forKey: agentId) != nil else { return false }
    return write(keys, in: dir)
  }

  private static func write(_ keys: [String: AgentKeyEntry], in dir: URL) -> Bool {
    let fm = FileManager.default
    do {
      try fm.createDirectory(at: dir, withIntermediateDirectories: true)
      let url = fileURL(in: dir)
      let encoder = JSONEncoder()
      encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
      let data = try encoder.encode(keys)
      try data.write(to: url, options: .atomic)
      try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
      return true
    } catch {
      return false
    }
  }
}
