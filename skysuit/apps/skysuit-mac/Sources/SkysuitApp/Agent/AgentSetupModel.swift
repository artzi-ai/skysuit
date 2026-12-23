import Foundation

/// The three steps of the establishment flow:
/// create the agent → test it → activate it.
enum AgentSetupStep: Int, CaseIterable {
  case create
  case test
  case activate

  var title: String {
    switch self {
    case .create: return "Create"
    case .test: return "Test"
    case .activate: return "Activate"
    }
  }

  var heading: String {
    switch self {
    case .create: return "Create an agent"
    case .test: return "Test your agent"
    case .activate: return "Activate your agent"
    }
  }

  var next: AgentSetupStep? {
    switch self {
    case .create: return .test
    case .test: return .activate
    case .activate: return nil
    }
  }

  var previous: AgentSetupStep? {
    switch self {
    case .create: return nil
    case .test: return .create
    case .activate: return .test
    }
  }
}

/// Where the wizard's typed key goes: the shared system key the API Keys pane writes (`api-keys.json`), or a key kept
/// for this agent only (`agent-keys.json` — never overwrites the system key).
enum AgentKeyChoice: String, Equatable {
  case system
  case custom
}

/// What the Create step holds — the fields the wizard asks for.
struct AgentSetupDraft: Equatable {
  var name: String = ""
  var provider: ModelProviderPreset = .local
  var model: String = ""
  var skin: String = "default"
  /// A cloud provider's API key typed in the Create step. Never stored on the
  /// roster record — the wizard saves it to `<data>/api-keys.json` (owner-only, 0600) or, when
  /// the choice is `.custom`, to `<data>/agent-keys.json` under this agent's id.
  var apiKey: String = ""
  /// System key vs a custom key for this agent. Default `.system` keeps the leg-5 flow.
  var keyChoice: AgentKeyChoice = .system

  /// The key kind the draft's provider needs — nil for Local.
  var keyKind: ApiKeyKind? { provider.apiKey }

  /// The name the record will carry: an empty field is the suit's own name.
  var resolvedName: String {
    let t = name.trimmingCharacters(in: .whitespacesAndNewlines)
    return t.isEmpty ? "Skysuit" : t
  }

  /// The model the record will carry: an empty field takes the provider's default.
  var resolvedModel: String {
    let t = model.trimmingCharacters(in: .whitespacesAndNewlines)
    return t.isEmpty ? provider.defaultModel : t
  }
}

/// The establishment wizard's state. Pure: no UI, no I/O — the wizard window
/// drives it, the Agents pane reads the roster it writes, and the tests hold its rules:
///
///   - nothing reaches the roster until Activate is pressed (`commit` writes `<data>/agents.json`)
///   - Activate is LOCKED until the isolated request passes 
///   - the audio echo, vision and the spoken reply are optional checks — they inform, they never
///     lock 
///
/// the compact "New agent" page drives this model on ONE page (the three steps are no
/// longer a visible sequence — the gate, the draft and `activate` are the same rules).
final class AgentSetupModel {
  private(set) var roster: AgentRoster
  var draft: AgentSetupDraft
  /// The record being edited.
  /// nil = the Create flow: a fresh record with a unique id.
  private(set) var editing: AgentRecord?
  private(set) var step: AgentSetupStep = .create
  private(set) var establishment = AgentEstablishment()
  /// The working record built from the draft when the wizard leaves Create.
  private(set) var record: AgentRecord?

  init(roster: AgentRoster, draft: AgentSetupDraft = AgentSetupDraft(), editing: AgentRecord? = nil) {
    self.roster = roster
    self.draft = draft
    self.editing = editing
  }

  /// True while the page edits an existing record instead of creating a new one.
  var isEditing: Bool { editing != nil }

  /// The Edit screen's starting draft: the record's own name, provider, model and
  /// effective skin. The key is never prefilled — the field stays empty and the saved key (the
  /// system key, or this agent's own) stands unless the user types a new one.
  static func draft(for record: AgentRecord, keyChoice: AgentKeyChoice = .system) -> AgentSetupDraft {
    AgentSetupDraft(
      name: record.name, provider: record.preset, model: record.model,
      skin: record.effectiveSkin, apiKey: "", keyChoice: keyChoice)
  }

  /// The candidate record for the draft. Create: id made unique against the roster, a fresh
  /// record — nothing is stored until Activate + `commit`. Edit: the existing record with the
  /// draft applied IN PLACE (same id, createdAt, shell switch; the picked skin becomes the
  /// record's own skin and any older preference is cleared so it is what the suit wears).
  @discardableResult
  func makeRecord(at date: Date = Date()) -> AgentRecord {
    if var existing = editing {
      existing.name = draft.resolvedName
      existing.provider = draft.provider.rawValue
      existing.model = draft.resolvedModel
      existing.skin = draft.skin
      existing.skinPreference = nil
      record = existing
      return existing
    }
    let r = AgentRecord.make(
      name: draft.name, provider: draft.provider, model: draft.model, skin: draft.skin,
      in: roster, at: date)
    record = r
    return r
  }

  /// Create → Test. Builds the record from the draft and starts the test gate clean — a
  /// re-entry after editing the config must re-run its two checks. False when not on Create.
  @discardableResult
  func advanceFromCreate(at date: Date = Date()) -> Bool {
    guard step == .create else { return false }
    _ = makeRecord(at: date)
    establishment = AgentEstablishment()
    step = .test
    return true
  }

  /// Test → Activate. Only when the required check has passed (fork 3: Activate is locked).
  @discardableResult
  func advanceFromTest() -> Bool {
    guard step == .test, establishment.canActivate else { return false }
    step = .activate
    return true
  }

  /// Step back one page (never past Create).
  func goBack() {
    if let prev = step.previous { step = prev }
  }

  // MARK: the test gate

  func markAudioEcho(passed: Bool) { establishment.audioEchoPassed = passed }
  func markRequest(passed: Bool) { establishment.requestPassed = passed }
  func markVision(passed: Bool) { establishment.visionPassed = passed }
  func markSpokenReply(passed: Bool) { establishment.spokenReplyPassed = passed }

  var checklist: [AgentEstablishment.Check] { establishment.checklist }
  var blockers: [String] { establishment.blockers }
  var canActivate: Bool { establishment.canActivate }

  // MARK: activate / stop

  /// Add (or replace) the record on the roster. `activate` also makes it the ONE active agent
  ///; false saves it inactive and
  /// leaves whichever agent is active alone. Nil while the required checks are unmet.
  /// In EDIT mode the record is replaced in place instead and
  /// `activate` is ignored — the active agent stays whichever one it was.
  /// The roster reaches disk only on `commit`.
  @discardableResult
  func create(activate: Bool, at date: Date = Date()) -> AgentRecord? {
    guard canActivate else { return nil }
    let r = record ?? makeRecord(at: date)
    if editing != nil {
      // Edit: replace the record in place — the roster never grows and whichever
      // agent is active stays active (an active edited agent picks up its new provider/model).
      roster.update(r)
    } else {
      roster.upsert(r)
      if activate { roster.activate(r.id) }
    }
    record = r
    return r
  }

  /// Add (or replace) the record on the roster and make it the ONE active agent.
  /// Nil while Activate is locked. The roster reaches disk only on `commit`.
  @discardableResult
  func activate(at date: Date = Date()) -> AgentRecord? {
    create(activate: true, at: date)
  }

  /// Stop the agent: no active id, every record stays on the roster.
  func stop() { roster.stop() }

  /// Write the roster to `<data>/agents.json` — the same store the Agents pane reads.
  @discardableResult
  func commit(in dir: URL) -> Bool { AgentRosterStore.write(roster, in: dir) }

  // MARK: the API key 

  /// The key the wizard should persist for the draft: a cloud provider with a non-empty key
  /// field that differs from the key already saved. Nil for Local, an empty field, or a key
  /// that is already saved (so re-pressing Test → never rewrites the file).
  static func newAPIKey(
    draft: AgentSetupDraft, saved: [String: String]
  ) -> (kind: ApiKeyKind, value: String)? {
    guard let kind = draft.keyKind else { return nil }
    let value = draft.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !value.isEmpty else { return nil }
    if saved[kind.rawValue]?.trimmingCharacters(in: .whitespacesAndNewlines) == value { return nil }
    return (kind, value)
  }

  /// The id the record for this draft will carry — the same rule `AgentRecord.make` applies, so a
  /// custom key can be stored under it before the record exists. In EDIT mode the record
  /// keeps its own id, so the custom key is read and saved under THAT id — never under a fresh
  /// unique slug (`muse-2`) that no roster record will ever carry.
  var resolvedAgentId: String { editing?.id ?? roster.uniqueId(for: draft.resolvedName) }

  /// Persist the draft's key when one was typed (no-op otherwise) — called before the Test step
  /// so the isolated request and the vision check find it.
  ///   - `.system`: `<data>/api-keys.json` (the shared system key, leg 5)
  ///   - `.custom`: `<data>/agent-keys.json` under this agent's id — never the system key
  @discardableResult
  func saveDraftKey(in dir: URL) -> Bool {
    guard let kind = draft.keyKind else { return false }
    if draft.keyChoice == .custom {
      let value = draft.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !value.isEmpty else { return false }
      if AgentKeyStore.key(for: resolvedAgentId, in: dir) == value { return false }
      return AgentKeyStore.set(kind, value: value, for: resolvedAgentId, in: dir)
    }
    guard let pending = Self.newAPIKey(draft: draft, saved: ApiKeyStore.load(in: dir)) else {
      return false
    }
    return ApiKeyStore.set(pending.kind, value: pending.value, in: dir)
  }

  /// The file the draft's typed key goes to — the system key store or this agent's own key store.
  func keyFileURL(in dir: URL) -> URL {
    draft.keyChoice == .custom ? AgentKeyStore.fileURL(in: dir) : ApiKeyStore.fileURL(in: dir)
  }

  /// The agent id whose custom key the Test step's pings should read: the working record once it
  /// exists, else the id the record will carry.
  var draftAgentId: String { record?.id ?? resolvedAgentId }
}

extension AgentRecord {
  /// One line the Agents pane and the wizard's Activate page show under the name.
  var rosterDetail: String {
    "\(preset.title) · \(model) · skin \(effectiveSkin) · id \(id)"
  }
}

/// `skysuit --agents` — the roster (`<data>/agents.json`) as JSON, the same way `--settings`
/// prints the settings screen's saved state. Read-only.
enum AgentsCLI {
  static func run(_ args: [String]) -> Int32? {
    guard args.dropFirst().first == "--agents" else { return nil }
    let root = SkysuitPaths.root()
    let dir = SkysuitPaths.dataDir(root: root)
    let roster = AgentRosterStore.read(in: dir)
    let out: [String: Any] = [
      "file": AgentRosterStore.path(in: dir).path,
      "active": roster.activeId ?? NSNull(),
      "needsFirstAgent": roster.needsFirstAgent,
      "agents": roster.agents.map { a in
        [
          "id": a.id, "name": a.name, "provider": a.provider, "model": a.model,
          "skin": a.skin, "effectiveSkin": a.effectiveSkin, "createdAt": a.createdAt,
        ] as [String: Any]
      },
    ]
    if let data = try? JSONSerialization.data(withJSONObject: out, options: [.prettyPrinted, .sortedKeys]),
      let s = String(data: data, encoding: .utf8)
    {
      print(s)
    } else {
      print("{}")
    }
    return 0
  }
}
