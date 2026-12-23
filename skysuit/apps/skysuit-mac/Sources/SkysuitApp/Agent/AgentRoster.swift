import Foundation

/// One agent on this Mac's roster — the record the establishment flow 
/// creates, lists, activates and stops.
///
/// Pure value type: the wizard writes it; the Settings → Agents pane and the menu-bar Agent item read it.
struct AgentRecord: Codable, Equatable {
  /// Stable slug, unique within the roster (`AgentRoster.uniqueId(for:)`).
  var id: String
  var name: String
  /// Model provider preset raw value (`ModelProviderPreset`: local | openrouter | gemini | openai | anthropic).
  var provider: String
  var model: String
  /// The agent's own SUGGESTED skin id — what the suit wears when this agent is created/activated.
  var skin: String
  /// The user's own skin pick for this agent. nil = the suggestion stands.
  var skinPreference: String?
  /// ISO-8601 stamp, `TranscriptFeed.isoStamp` format.
  var createdAt: String
  /// The shell switch: true = "Allow always" was chosen on the approval
  /// card — the agent may run commands on this Mac freely from now on (the host runs the claude
  /// CLI with permissions bypassed, no more cards). nil/false = every command asks on a card.
  var shellAccess: Bool? = nil

  var shellEnabled: Bool { shellAccess == true }

  var preset: ModelProviderPreset { ModelProviderPreset(rawValue: provider) ?? .local }

  /// The skin the suit wears for this agent: the user's preference first, else the agent's own suggestion.
  var effectiveSkin: String {
    let p = (skinPreference ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    return p.isEmpty ? skin : p
  }
}

extension AgentRecord {
  /// A fresh record from the wizard's Create step: id made unique against the roster, an empty model
  /// takes the provider's default, an empty name is the suit's name.
  static func make(
    name: String, provider: ModelProviderPreset, model: String, skin: String,
    in roster: AgentRoster, at date: Date = Date()
  ) -> AgentRecord {
    let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
    let trimmedModel = model.trimmingCharacters(in: .whitespacesAndNewlines)
    return AgentRecord(
      id: roster.uniqueId(for: trimmedName.isEmpty ? "Skysuit" : trimmedName),
      name: trimmedName.isEmpty ? "Skysuit" : trimmedName,
      provider: provider.rawValue,
      model: trimmedModel.isEmpty ? provider.defaultModel : trimmedModel,
      skin: skin,
      skinPreference: nil,
      createdAt: TranscriptFeed.isoStamp(date))
  }
}

/// The roster: the agents this Mac has been given plus the single active id. Kept in `<data>/agents.json`, beside `api-keys.json`,
/// `agent-pick.json` and `status.json`.
struct AgentRoster: Equatable {
  var agents: [AgentRecord] = []
  /// The ONE active agent's id. nil = no agent active (stopped).
  var activeId: String?

  var isEmpty: Bool { agents.isEmpty }

  /// First run: no agent exists yet ⇒ the establishment flow opens itself (like p89 `shouldAutoOpenAgentSetup`).
  var needsFirstAgent: Bool { agents.isEmpty }

  var active: AgentRecord? {
    guard let id = activeId else { return nil }
    return agents.first { $0.id == id }
  }

  func agent(_ id: String) -> AgentRecord? { agents.first { $0.id == id } }

  /// A lower-case dash slug from the name (never empty).
  static func slug(_ name: String) -> String {
    let lower = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    let mapped = lower.map { ch -> Character in (ch.isLetter || ch.isNumber) ? ch : "-" }
    let collapsed = String(mapped).split(separator: "-").joined(separator: "-")
    return collapsed.isEmpty ? "agent" : collapsed
  }

  /// A slug that no record on the roster already holds: muse, muse-2, muse-3, …
  func uniqueId(for name: String) -> String {
    let base = AgentRoster.slug(name)
    let taken = Set(agents.map(\.id))
    if !taken.contains(base) { return base }
    var n = 2
    while taken.contains("\(base)-\(n)") { n += 1 }
    return "\(base)-\(n)"
  }

  /// Add or replace a record by id. Replacing never changes which agent is active.
  @discardableResult
  mutating func upsert(_ record: AgentRecord) -> AgentRecord {
    if let i = agents.firstIndex(where: { $0.id == record.id }) {
      agents[i] = record
    } else {
      agents.append(record)
    }
    return record
  }

  /// Replace an existing record IN PLACE: same id, same position on
  /// the roster, the active id untouched. Unlike `upsert` it never appends — false when the id
  /// is not on the roster.
  @discardableResult
  mutating func update(_ record: AgentRecord) -> Bool {
    guard let i = agents.firstIndex(where: { $0.id == record.id }) else { return false }
    agents[i] = record
    return true
  }

  /// Remove an agent; when it was the active one, nothing is active afterwards.
  @discardableResult
  mutating func remove(_ id: String) -> Bool {
    guard let i = agents.firstIndex(where: { $0.id == id }) else { return false }
    agents.remove(at: i)
    if activeId == id { activeId = nil }
    return true
  }

  /// Activate exactly one agent — the previous active one is replaced (never two active at once).
  /// False when the id is not on the roster.
  @discardableResult
  mutating func activate(_ id: String) -> Bool {
    guard agents.contains(where: { $0.id == id }) else { return false }
    activeId = id
    return true
  }

  /// Stop the agent connection: no agent active; every record stays on the roster.
  mutating func stop() { activeId = nil }

  /// Save the user's skin pick for an agent's skin. An empty pick clears the
  /// preference so the agent's own suggestion stands again.
  @discardableResult
  mutating func setSkinPreference(_ skin: String, for id: String) -> Bool {
    guard let i = agents.firstIndex(where: { $0.id == id }) else { return false }
    let trimmed = skin.trimmingCharacters(in: .whitespacesAndNewlines)
    agents[i].skinPreference = trimmed.isEmpty ? nil : trimmed
    return true
  }

  /// Flip one agent's shell switch ("Allow always" on the approval card switches it
  /// on; Settings → Agents shows it and can switch it back off).
  @discardableResult
  mutating func setShellAccess(_ on: Bool, for id: String) -> Bool {
    guard let i = agents.firstIndex(where: { $0.id == id }) else { return false }
    agents[i].shellAccess = on
    return true
  }
}

enum AgentRosterStore {
  static let fileName = "agents.json"

  static func path(in dir: URL) -> URL { dir.appendingPathComponent(fileName, isDirectory: false) }

  private struct FileBody: Codable {
    var active: String?
    var agents: [AgentRecord]
  }

  /// Read the roster. A missing or unreadable file is the empty roster (and no active agent);
  /// an active id that names no record on the roster reads as no agent active.
  static func read(in dir: URL) -> AgentRoster {
    guard let data = try? Data(contentsOf: path(in: dir)),
      let body = try? JSONDecoder().decode(FileBody.self, from: data)
    else { return AgentRoster() }
    var roster = AgentRoster(agents: body.agents, activeId: body.active)
    if let id = roster.activeId, roster.agent(id) == nil { roster.activeId = nil }
    return roster
  }

  /// Write the roster atomically (pretty + sorted keys, like `agent-pick.json` / `api-keys.json`).
  @discardableResult
  static func write(_ roster: AgentRoster, in dir: URL) -> Bool {
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    guard let data = try? encoder.encode(FileBody(active: roster.activeId, agents: roster.agents))
    else { return false }
    return (try? data.write(to: path(in: dir), options: .atomic)) != nil
  }
}

/// The active agent's provider/model reaching the host's model config.
///
/// Activate (the wizard and the Agents pane) writes `<data>/agents.json` only, while `host.ts`
/// builds its provider from `config.model` — so on a fresh install Activate left the preset at
/// `local` (127.0.0.1:11434, nothing listening) and every spoken turn died
/// `hostd: turn failed — fetch failed`. Called from
/// `AppController.applyAgentRoster`, the one funnel every activation path goes through.
enum AgentModelBinding {
  /// Write the active record's preset + model into the settings config. A stopped roster (no active agent) leaves the config
  /// untouched. For a local agent the baseUrl the user set is kept; a cloud provider carries no
  /// local baseUrl.
  @discardableResult
  static func applyActive(_ roster: AgentRoster, root: URL) -> Bool {
    guard let active = roster.active else { return false }
    let base = active.preset == .local ? SettingsConfigStore.read(root: root).baseUrl : ""
    return SettingsConfigStore.write(
      provider: active.preset, model: active.model, baseUrl: base, root: root,
      identityName: active.name)
  }
}

/// The establishment flow's test gate: Activate is LOCKED
/// until the isolated request passes. The audio echo, the vision check and the spoken reply are
/// optional — they inform, they never lock. the echo used to be required too, but
/// on a fresh Mac the local Whisper ASR isn't installed, so the echo could not pass and the
/// Create button stayed disabled — no agent could be created at all; the audio stack is set up
/// from the page (Set up audio stack…) or later from Settings → Echo tests.
struct AgentEstablishment: Equatable {
  /// Optional — the audio echo test (Settings → Echo tests): speak → transcript → played back.
  var audioEchoPassed = false
  /// Test 1 (the one required check) — the isolated request: one short loop with the user's
  /// input, the response shown.
  var requestPassed = false
  /// Optional — vision (screen → model) and a spoken reply; neither gates Activate.
  var visionPassed = false
  var spokenReplyPassed = false

  struct Check: Equatable {
    var id: String
    var title: String
    var passed: Bool
    var required: Bool
  }

  /// Why Activate is still locked (empty = Activate may be pressed).
  var blockers: [String] {
    var out: [String] = []
    if !requestPassed { out.append("Isolated request has not passed yet") }
    return out
  }

  var canActivate: Bool { blockers.isEmpty }

  /// The checklist the wizard's Activate step shows, in order.
  var checklist: [Check] {
    [
      Check(id: "audio", title: "Audio echo (optional)", passed: audioEchoPassed, required: false),
      Check(id: "request", title: "Isolated request", passed: requestPassed, required: true),
      Check(id: "vision", title: "Vision (optional)", passed: visionPassed, required: false),
      Check(id: "spokenReply", title: "Spoken reply (optional)", passed: spokenReplyPassed, required: false),
    ]
  }
}
