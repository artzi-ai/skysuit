import Foundation

/// the CALLOUT WORD — the name the listener answers
/// to ("charlie, can you see the screen"). Two questions the Audio stack window answers without
/// running an agent turn:
///
///   1. WHICH NAMES are addressed — `config.identity.name` plus the ACTIVE roster agent's name
///      (the same list `packages/audio/src/listen-cli.ts` `addressedNames()` builds); and
///   2. WOULD A TRANSCRIPT be marked will-act — the same rule `packages/audio/src/address.ts`
///      `nameAddresser()` applies (a word-boundary hit on a name, or the squished fallback that
///      survives Whisper splitting a compound name into two words).
///
/// The Swift side is a mirror of the listener's own rule for the test card only — the listener
/// remains the one that actually marks rows.

struct CalloutWordTest: Equatable {
  /// what Whisper heard
  let heard: String
  /// would the name addresser mark the row will-act
  let addressed: Bool
  /// why ("heard \"charlie\"" / "heard \"Skysuit\" (ASR-split)"), nil when not addressed
  let reason: String?
}

enum CalloutWord {
  static let defaultName = "Skysuit"

  /// The names the listener addresses: `config.identity.name` plus the ACTIVE roster agent's
  /// name — deduped case-insensitively, trimmed, empties dropped (listen-cli.ts addressedNames).
  static func addressedNames(root: URL) -> [String] {
    let cfg = SkinController.readConfig(root: root)
    let dataDir = SkysuitPaths.dataDir(root: root, configDataDir: cfg.dataDir)
    return normalizeNames([cfg.agentName, AgentRosterStore.read(in: dataDir).active?.name])
  }

  static func normalizeNames(_ raw: [String?]) -> [String] {
    var out: [String] = []
    for value in raw {
      let trimmed = (value ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
      if trimmed.isEmpty { continue }
      if out.contains(where: { $0.lowercased() == trimmed.lowercased() }) { continue }
      out.append(trimmed)
    }
    return out
  }

  /// Lowercase, letters+digits only — the JS `squish` the listener uses (kept unicode so a
  /// Hebrew callout word still has a key).
  static func squish(_ text: String) -> String {
    String(text.lowercased().unicodeScalars.filter {
      CharacterSet.alphanumerics.contains($0)
    })
  }

  private static func escapeRegex(_ text: String) -> String {
    var out = ""
    for ch in text {
      if "\\^$|()[]{}*+?.-".contains(ch) { out.append("\\") }
      out.append(ch)
    }
    return out
  }

  /// Would the listener's name addresser mark this transcript will-act?
  static func verdict(heard: String, names: [String]) -> CalloutWordTest {
    let trimmed = heard.trimmingCharacters(in: .whitespacesAndNewlines)
    let list = normalizeNames(names)
    guard !trimmed.isEmpty, !list.isEmpty else {
      return CalloutWordTest(heard: trimmed, addressed: false, reason: nil)
    }
    let pattern = "\\b(" + list.map(escapeRegex).joined(separator: "|") + ")\\b"
    if let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) {
      let ns = trimmed as NSString
      let range = NSRange(location: 0, length: ns.length)
      if let match = re.firstMatch(in: trimmed, range: range) {
        let hit = ns.substring(with: match.range(at: 1))
        return CalloutWordTest(heard: trimmed, addressed: true, reason: "heard \"\(hit)\"")
      }
    }
    let flat = squish(trimmed)
    for name in list {
      let key = squish(name)
      if !key.isEmpty, flat.contains(key) {
        return CalloutWordTest(heard: trimmed, addressed: true, reason: "heard \"\(name)\" (ASR-split)")
      }
    }
    return CalloutWordTest(heard: trimmed, addressed: false, reason: nil)
  }

  /// One plain sentence for the card — what will happen to this transcript.
  static func describe(_ verdict: CalloutWordTest, names: [String]) -> String {
    if verdict.heard.isEmpty { return "Nothing heard — hold the button while you say the callout word." }
    if verdict.addressed {
      let why = verdict.reason.map { " (\($0))" } ?? ""
      return "Heard: “\(verdict.heard)” → ADDRESSED\(why) — the agent would act on it."
    }
    let list = names.isEmpty ? "no callout word is configured" : names.map { "“\($0)”" }.joined(separator: ", ")
    return "Heard: “\(verdict.heard)” → not addressed — say \(list) first; the agent would ignore this one."
  }

  /// Write the callout word into `config.identity.name` (the writable config, keeping the rest
  /// of the file) — an empty name removes the key (the listener then falls back to the app
  /// default "Skysuit").
  @discardableResult
  static func writeName(_ name: String, root: URL) -> Bool {
    let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
    let url = SettingsConfigStore.writableConfigURL(root: root)
    var obj: [String: Any] = [:]
    for candidate in [url] + SkysuitPaths.configCandidates(root: root) {
      if let data = try? Data(contentsOf: candidate),
        let existing = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
      {
        obj = existing
        break
      }
    }
    var identity = (obj["identity"] as? [String: Any]) ?? [:]
    if trimmed.isEmpty { identity.removeValue(forKey: "name") } else { identity["name"] = trimmed }
    obj["identity"] = identity
    do {
      try FileManager.default.createDirectory(
        at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
      let data = try JSONSerialization.data(
        withJSONObject: obj, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
      try data.write(to: url, options: .atomic)
      return true
    } catch {
      return false
    }
  }
}
