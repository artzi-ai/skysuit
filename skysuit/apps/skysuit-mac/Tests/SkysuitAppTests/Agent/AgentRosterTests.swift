import Foundation
import XCTest
@testable import SkysuitApp

final class AgentRosterTests: XCTestCase {
  private func tempDir() -> URL {
    let dir = URL(fileURLWithPath: "/tmp/sw-roster-\(UUID().uuidString.prefix(8))", isDirectory: true)
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
  }

  private func record(_ name: String, skin: String = "hal9000", provider: ModelProviderPreset = .openrouter)
    -> AgentRecord
  {
    AgentRecord(
      id: AgentRoster.slug(name), name: name, provider: provider.rawValue,
      model: provider.defaultModel, skin: skin, skinPreference: nil, createdAt: "2026-12-23T14:00:00.000Z")
  }

  // MARK: - The roster is ONE active at a time 

  func testActivateReplacesThePreviousAgentAndNeverAllowsTwo() {
    var roster = AgentRoster()
    roster.upsert(record("Muse"))
    roster.upsert(record("Loom"))
    XCTAssertNil(roster.active, "nothing active until activated")
    XCTAssertEqual(roster.agents.count, 2)

    XCTAssertTrue(roster.activate("muse"))
    XCTAssertEqual(roster.activeId, "muse")
    XCTAssertEqual(roster.active?.name, "Muse")

    XCTAssertTrue(roster.activate("loom"))
    XCTAssertEqual(roster.activeId, "loom", "activating a second agent replaces the first — one active")
    XCTAssertEqual(roster.agents.filter { $0.id == roster.activeId }.count, 1)
    XCTAssertEqual(roster.active?.name, "Loom")

    XCTAssertFalse(roster.activate("nobody"), "an id not on the roster cannot be activated")
    XCTAssertEqual(roster.activeId, "loom", "and the active agent is unchanged")
  }

  func testStopClearsTheActiveAgentAndKeepsTheRoster() {
    var roster = AgentRoster()
    roster.upsert(record("Muse"))
    roster.activate("muse")
    roster.stop()
    XCTAssertNil(roster.activeId)
    XCTAssertNil(roster.active)
    XCTAssertEqual(roster.agents.map(\.id), ["muse"], "stop never drops a record")
  }

  func testRemoveClearsTheActiveAgentButOnlyWhenItWasTheActiveOne() {
    var roster = AgentRoster()
    roster.upsert(record("Muse"))
    roster.upsert(record("Loom"))
    roster.activate("muse")

    XCTAssertFalse(roster.remove("nobody"))
    XCTAssertTrue(roster.remove("loom"))
    XCTAssertEqual(roster.activeId, "muse", "removing an inactive agent leaves the active one")

    XCTAssertTrue(roster.remove("muse"))
    XCTAssertNil(roster.activeId, "removing the active agent leaves nobody active")
    XCTAssertTrue(roster.agents.isEmpty)
  }

  // MARK: - First run + ids

  func testNeedsFirstAgentOnlyWhileTheRosterIsEmpty() {
    var roster = AgentRoster()
    XCTAssertTrue(roster.needsFirstAgent)
    roster.upsert(record("Muse"))
    XCTAssertFalse(roster.needsFirstAgent)
  }

  func testSlugAndUniqueIdMakeStableDistinctIds() {
    XCTAssertEqual(AgentRoster.slug("  Muse of Light "), "muse-of-light")
    XCTAssertEqual(AgentRoster.slug("!!!"), "agent", "a name with no letters still gets an id")
    XCTAssertEqual(AgentRoster.slug(""), "agent")

    var roster = AgentRoster()
    XCTAssertEqual(roster.uniqueId(for: "Muse"), "muse")
    roster.upsert(record("Muse"))
    XCTAssertEqual(roster.uniqueId(for: "Muse"), "muse-2")
    roster.upsert(record("Muse 2"))
    XCTAssertEqual(roster.uniqueId(for: "Muse"), "muse-3")
  }

  func testMakeFillsTheProviderDefaultModelAndTheSuiteNameForEmptyInput() {
    let roster = AgentRoster()
    let filled = AgentRecord.make(
      name: "  ", provider: .local, model: "  ", skin: "default", in: roster,
      at: Date(timeIntervalSince1970: 0))
    XCTAssertEqual(filled.name, "Skysuit")
    XCTAssertEqual(filled.id, "skysuit")
    XCTAssertEqual(filled.model, ModelProviderPreset.local.defaultModel)
    XCTAssertEqual(filled.skin, "default")
    XCTAssertNil(filled.skinPreference)
    XCTAssertEqual(filled.createdAt, TranscriptFeed.isoStamp(Date(timeIntervalSince1970: 0)))

    let named = AgentRecord.make(
      name: " Muse ", provider: .gemini, model: " gemini-2.5-pro ", skin: "wheatley", in: roster)
    XCTAssertEqual(named.name, "Muse")
    XCTAssertEqual(named.id, "muse")
    XCTAssertEqual(named.model, "gemini-2.5-pro")
    XCTAssertEqual(named.provider, "gemini")
    XCTAssertEqual(named.preset, .gemini)
  }

  // MARK: - Skin suggestion vs the user's preference (fork 2)

  func testEffectiveSkinIsTheSuggestionUntilTheUserPicksOne() {
    var roster = AgentRoster()
    roster.upsert(record("Muse", skin: "hal9000"))
    XCTAssertEqual(roster.agent("muse")?.effectiveSkin, "hal9000")

    XCTAssertTrue(roster.setSkinPreference("cylon", for: "muse"))
    XCTAssertEqual(roster.agent("muse")?.effectiveSkin, "cylon", "the user's pick wins over the suggestion")
    XCTAssertEqual(roster.agent("muse")?.skin, "hal9000", "the suggestion itself is kept")

    XCTAssertTrue(roster.setSkinPreference("  ", for: "muse"))
    XCTAssertNil(roster.agent("muse")?.skinPreference, "an empty pick clears it")
    XCTAssertEqual(roster.agent("muse")?.effectiveSkin, "hal9000")

    XCTAssertFalse(roster.setSkinPreference("cylon", for: "nobody"))
  }

  // MARK: - The store (data/agents.json)

  func testRosterStoreRoundTripsIncludingTheActiveAgent() {
    let dir = tempDir()
    XCTAssertEqual(AgentRosterStore.path(in: dir).lastPathComponent, "agents.json")
    XCTAssertEqual(AgentRosterStore.read(in: dir), AgentRoster(), "a missing file is the empty roster")

    var roster = AgentRoster()
    roster.upsert(record("Muse"))
    roster.upsert(record("Loom", skin: "cylon", provider: .local))
    roster.setSkinPreference("spark", for: "muse")
    roster.activate("loom")
    XCTAssertTrue(AgentRosterStore.write(roster, in: dir))

    let back = AgentRosterStore.read(in: dir)
    XCTAssertEqual(back, roster)
    XCTAssertEqual(back.activeId, "loom")
    XCTAssertEqual(back.agent("muse")?.skinPreference, "spark")
    XCTAssertEqual(back.agent("loom")?.preset, .local)
  }

  func testCorruptFileAndDanglingActiveReadAsEmptyAndNoActive() throws {
    let dir = tempDir()
    try Data("{not json".utf8).write(to: AgentRosterStore.path(in: dir))
    XCTAssertEqual(AgentRosterStore.read(in: dir), AgentRoster())

    let body: [String: Any] = [
      "active": "ghost",
      "agents": [
        [
          "id": "muse", "name": "Muse", "provider": "openrouter", "model": "openrouter/auto",
          "skin": "hal9000", "createdAt": "2026-12-23T14:00:00.000Z",
        ]
      ],
    ]
    try JSONSerialization.data(withJSONObject: body).write(to: AgentRosterStore.path(in: dir))
    let read = AgentRosterStore.read(in: dir)
    XCTAssertEqual(read.agents.map(\.id), ["muse"])
    XCTAssertNil(read.activeId, "an active id that names no record is no active agent")
  }

  // MARK: - Activate points the host's model config at the active agent (seg13 "fetch failed")

  /// A root holding a fresh-install config (preset local) beside an empty data dir, like the
  /// bundle's ~/.skysuit after the installer wrote the default config.
  private func freshInstallRoot() -> URL {
    let root = tempDir()
    let configDir = root.appendingPathComponent("config")
    try? FileManager.default.createDirectory(at: configDir, withIntermediateDirectories: true)
    try? """
    {
      "preset": "local",
      "model": { "provider": "local", "model": "qwen2.5:7b-instruct", "baseUrl": "http://127.0.0.1:11434/v1" },
      "audio": { "diarization": true }
    }
    """.write(
      to: configDir.appendingPathComponent("skysuit.config.json"), atomically: true,
      encoding: .utf8)
    return root
  }

  func testApplyActiveWritesTheActiveAgentsProviderAndModelIntoTheModelConfig() {
    let root = freshInstallRoot()
    XCTAssertEqual(SettingsConfigStore.read(root: root).preset, .local, "the fresh install is local")

    var roster = AgentRoster()
    var cloud = record("Skysuit", provider: .openrouter)
    cloud.model = "google/gemini-3.8-flash"
    roster.upsert(cloud)
    roster.activate("skysuit")

    XCTAssertTrue(AgentModelBinding.applyActive(roster, root: root))
    let settings = SettingsConfigStore.read(root: root)
    XCTAssertEqual(settings.provider, "openrouter", "Activate moves the host's provider off local")
    XCTAssertEqual(settings.model, "google/gemini-3.8-flash", "and carries the agent's own model")

    // the rest of the config survives (the same merged write the Settings pane does)
    let data = try? Data(contentsOf: root.appendingPathComponent("config/skysuit.config.json"))
    let obj = (try? JSONSerialization.jsonObject(with: data ?? Data())) as? [String: Any]
    XCTAssertNotNil(obj?["audio"], "other config sections survive")
    let model = obj?["model"] as? [String: Any]
    XCTAssertNil(model?["baseUrl"], "a cloud provider carries no local baseUrl")
  }

  func testApplyActiveLeavesTheConfigAloneWhenNoAgentIsActive() {
    let root = freshInstallRoot()
    var roster = AgentRoster()
    roster.upsert(record("Skysuit", provider: .openrouter))
    XCTAssertFalse(AgentModelBinding.applyActive(roster, root: root), "stopped: nothing is active")
    XCTAssertEqual(SettingsConfigStore.read(root: root).preset, .local, "the config is untouched")
  }

  func testApplyActiveKeepsTheLocalBaseUrlForALocalAgent() {
    let root = freshInstallRoot()
    var roster = AgentRoster()
    var local = record("Skysuit", provider: .local)
    local.model = "qwen3.6:latest"
    roster.upsert(local)
    roster.activate("skysuit")
    XCTAssertTrue(AgentModelBinding.applyActive(roster, root: root))
    let settings = SettingsConfigStore.read(root: root)
    XCTAssertEqual(settings.provider, "local")
    XCTAssertEqual(settings.model, "qwen3.6:latest", "the agent's model reaches config.model")
    XCTAssertEqual(
      settings.baseUrl, "http://127.0.0.1:11434/v1", "a local agent keeps the baseUrl the user set")
  }

  // MARK: - Activate writes the agent's NAME as identity.name — the wake word 

  func testApplyActiveWritesTheActiveAgentsNameAsTheWakeWordIdentity() {
    let root = freshInstallRoot()
    var roster = AgentRoster()
    roster.upsert(record("Agent", provider: .openai))
    roster.activate("agent")

    XCTAssertTrue(AgentModelBinding.applyActive(roster, root: root))
    let data = try? Data(contentsOf: root.appendingPathComponent("config/skysuit.config.json"))
    let obj = (try? JSONSerialization.jsonObject(with: data ?? Data())) as? [String: Any]
    let identity = obj?["identity"] as? [String: Any]
    XCTAssertEqual(
      identity?["name"] as? String, "Agent",
      "the wizard's Agent Name reaches identity.name — the listener's wake word")
  }

  func testApplyActiveKeepsTheOtherIdentityFieldsWhenItWritesTheName() {
    let root = freshInstallRoot()
    let file = root.appendingPathComponent("config/skysuit.config.json")
    let seeded = """
    {
      "preset": "local",
      "identity": { "name": "Skysuit", "persona": "You see the screen.", "skin": "hal9000" }
    }
    """
    try? seeded.write(to: file, atomically: true, encoding: .utf8)

    var roster = AgentRoster()
    roster.upsert(record("Muse", provider: .openrouter))
    roster.activate("muse")
    XCTAssertTrue(AgentModelBinding.applyActive(roster, root: root))

    let data = try? Data(contentsOf: file)
    let obj = (try? JSONSerialization.jsonObject(with: data ?? Data())) as? [String: Any]
    let identity = obj?["identity"] as? [String: Any]
    XCTAssertEqual(identity?["name"] as? String, "Muse")
    XCTAssertEqual(identity?["persona"] as? String, "You see the screen.", "persona survives the merge")
    XCTAssertEqual(identity?["skin"] as? String, "hal9000", "skin survives the merge")
  }

  // MARK: - The establishment gate (fork 3, amended: audio echo optional)

  func testActivateIsLockedUntilTheIsolatedRequestPasses() {
    var gate = AgentEstablishment()
    XCTAssertFalse(gate.canActivate)
    XCTAssertEqual(gate.blockers, ["Isolated request has not passed yet"])

    gate.audioEchoPassed = true
    XCTAssertFalse(gate.canActivate, "the audio echo alone does not unlock Activate")

    gate.requestPassed = true
    XCTAssertTrue(gate.canActivate)
    XCTAssertTrue(gate.blockers.isEmpty)

    gate.audioEchoPassed = false
    XCTAssertTrue(gate.canActivate, "the audio echo no longer locks Activate")
    XCTAssertTrue(gate.blockers.isEmpty)
  }

  func testOptionalVisionAndSpokenReplyNeverLockActivate() {
    var gate = AgentEstablishment(audioEchoPassed: true, requestPassed: true)
    gate.visionPassed = false
    gate.spokenReplyPassed = false
    XCTAssertTrue(gate.canActivate, "vision and spoken reply are optional checks")

    let onlyOptional = AgentEstablishment(visionPassed: true, spokenReplyPassed: true)
    XCTAssertFalse(onlyOptional.canActivate, "the optional checks alone unlock nothing")
    XCTAssertEqual(onlyOptional.blockers.count, 1)
  }

  func testChecklistListsRequiredThenOptionalInOrder() {
    let gate = AgentEstablishment(audioEchoPassed: true)
    let list = gate.checklist
    XCTAssertEqual(list.map(\.id), ["audio", "request", "vision", "spokenReply"])
    XCTAssertEqual(list.map(\.required), [false, true, false, false])
    XCTAssertEqual(list.map(\.passed), [true, false, false, false])
  }
}
