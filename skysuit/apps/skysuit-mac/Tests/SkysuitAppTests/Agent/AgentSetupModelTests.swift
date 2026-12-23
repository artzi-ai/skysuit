import XCTest
@testable import SkysuitApp

final class AgentSetupModelTests: XCTestCase {
  private func tempDir() -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("agent-setup-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
  }

  private func draft(
    name: String = "Muse", provider: ModelProviderPreset = .local, model: String = "",
    skin: String = "default", apiKey: String = "", keyChoice: AgentKeyChoice = .system
  ) -> AgentSetupDraft {
    AgentSetupDraft(name: name, provider: provider, model: model, skin: skin, apiKey: apiKey, keyChoice: keyChoice)
  }

  // MARK: — create

  func testCreateBuildsTheRecordFromTheDraftAndNeverTouchesTheRoster() {
    let model = AgentSetupModel(roster: AgentRoster(), draft: draft())
    XCTAssertEqual(model.step, .create)
    XCTAssertNil(model.record)

    XCTAssertTrue(model.advanceFromCreate())
    XCTAssertEqual(model.step, .test)
    XCTAssertEqual(model.record?.name, "Muse")
    XCTAssertEqual(model.record?.id, "muse")
    XCTAssertEqual(model.record?.provider, "local")
    XCTAssertEqual(model.record?.skin, "default")
    XCTAssertTrue(model.roster.isEmpty, "nothing reaches the roster before Activate")
  }

  func testEmptyNameAndModelTakeTheSuitNameAndTheProviderDefault() {
    let model = AgentSetupModel(roster: AgentRoster(), draft: draft(name: "   ", provider: .openrouter, model: "  "))
    XCTAssertEqual(model.draft.resolvedName, "Skysuit")
    XCTAssertEqual(model.draft.resolvedModel, "openrouter/auto")
    XCTAssertTrue(model.advanceFromCreate())
    XCTAssertEqual(model.record?.name, "Skysuit")
    XCTAssertEqual(model.record?.model, "openrouter/auto")
  }

  func testAnExplicitModelWinsOverTheProviderDefault() {
    let model = AgentSetupModel(roster: AgentRoster(), draft: draft(provider: .gemini, model: "gemini-2.5-pro"))
    XCTAssertTrue(model.advanceFromCreate())
    XCTAssertEqual(model.record?.model, "gemini-2.5-pro")
  }

  func testASecondAgentWithTheSameNameGetsAUniqueId() {
    var roster = AgentRoster()
    roster.upsert(
      AgentRecord(
        id: "muse", name: "Muse", provider: "local", model: "qwen2.5:7b-instruct", skin: "default",
        skinPreference: nil, createdAt: "2026-12-23T12:00:00.000Z"))
    let model = AgentSetupModel(roster: roster, draft: draft(name: "Muse"))
    XCTAssertTrue(model.advanceFromCreate())
    XCTAssertEqual(model.record?.id, "muse-2")
  }

  func testAdvanceFromCreateOnlyMovesFromCreate() {
    let model = AgentSetupModel(roster: AgentRoster(), draft: draft())
    XCTAssertTrue(model.advanceFromCreate())
    XCTAssertFalse(model.advanceFromCreate(), "already on Test")
  }

  // MARK: — the test gate (fork 3, amended: audio echo optional)

  func testActivateIsLockedUntilTheIsolatedRequestPasses() {
    let model = AgentSetupModel(roster: AgentRoster(), draft: draft())
    XCTAssertTrue(model.advanceFromCreate())

    XCTAssertFalse(model.canActivate)
    XCTAssertEqual(model.blockers.count, 1)
    XCTAssertFalse(model.advanceFromTest(), "Test → Activate is refused while locked")
    XCTAssertNil(model.activate())

    model.markAudioEcho(passed: true)
    XCTAssertFalse(model.canActivate, "the audio echo alone does not unlock Activate")
    XCTAssertEqual(model.blockers.count, 1)

    model.markRequest(passed: true)
    XCTAssertTrue(model.canActivate)
    XCTAssertTrue(model.blockers.isEmpty)
  }

  /// an agent can be created with the prompt test alone — the audio echo is
  /// optional (a fresh Mac has no local Whisper model until the audio stack is set up).
  func testCreateNeedsOnlyTheIsolatedRequest() {
    let model = AgentSetupModel(roster: AgentRoster(), draft: draft(name: "Muse"))
    XCTAssertTrue(model.advanceFromCreate())
    model.markRequest(passed: true)
    XCTAssertTrue(model.canActivate, "the audio echo no longer gates Create")
    let record = model.create(activate: true)
    XCTAssertEqual(record?.name, "Muse")
    XCTAssertEqual(model.roster.agents.map(\.id), [record!.id])
  }

  func testOptionalChecksInformButNeverLock() {
    let model = AgentSetupModel(roster: AgentRoster(), draft: draft())
    XCTAssertTrue(model.advanceFromCreate())
    model.markAudioEcho(passed: true)
    model.markRequest(passed: true)
    XCTAssertTrue(model.canActivate, "vision and the spoken reply are optional")

    let checklist = model.checklist
    XCTAssertEqual(checklist.map(\.id), ["audio", "request", "vision", "spokenReply"])
    XCTAssertEqual(checklist.filter(\.required).map(\.id), ["request"])
    XCTAssertFalse(checklist.first { $0.id == "audio" }!.required, "the audio echo is optional")
    XCTAssertFalse(checklist.first { $0.id == "vision" }!.passed)
  }

  func testReenteringCreateResetsTheGate() {
    let model = AgentSetupModel(roster: AgentRoster(), draft: draft())
    XCTAssertTrue(model.advanceFromCreate())
    model.markAudioEcho(passed: true)
    model.markRequest(passed: true)
    XCTAssertTrue(model.advanceFromTest())
    XCTAssertEqual(model.step, .activate)

    model.goBack()
    model.goBack()
    XCTAssertEqual(model.step, .create)
    XCTAssertTrue(model.advanceFromCreate())
    XCTAssertFalse(model.canActivate, "a re-entered Create starts the test gate clean")
  }

  // MARK: — activate / stop / commit

  func testActivateMakesTheNewAgentTheOneActiveAndReplacesThePrevious() {
    var roster = AgentRoster()
    roster.upsert(
      AgentRecord(
        id: "old", name: "Old", provider: "local", model: "qwen2.5:7b-instruct", skin: "default",
        skinPreference: nil, createdAt: "2026-12-23T09:00:00.000Z"))
    roster.activate("old")

    let model = AgentSetupModel(roster: roster, draft: draft(name: "Muse", skin: "hal"))
    XCTAssertTrue(model.advanceFromCreate())
    model.markAudioEcho(passed: true)
    model.markRequest(passed: true)
    XCTAssertTrue(model.advanceFromTest())
    let record = model.activate()

    XCTAssertEqual(record?.id, "muse")
    XCTAssertEqual(model.roster.activeId, "muse")
    XCTAssertEqual(model.roster.agents.count, 2, "the previous agent stays on the roster")
    XCTAssertEqual(model.roster.active?.name, "Muse")
    XCTAssertEqual(model.roster.active?.effectiveSkin, "hal")
  }

  func testActivateAddsExactlyOneRecordAndMakesItActive() {
    let model = AgentSetupModel(roster: AgentRoster(), draft: draft(name: "Muse", model: "first"))
    XCTAssertTrue(model.advanceFromCreate())
    model.markAudioEcho(passed: true)
    model.markRequest(passed: true)
    _ = model.activate()
    XCTAssertEqual(model.roster.agents.count, 1)
    XCTAssertEqual(model.roster.activeId, "muse")
  }

  /// the Create button's "Activate the agent right away" checkbox — off saves
  /// the new agent on the roster INACTIVE and leaves whichever agent is active alone.
  func testCreateWithoutActivateAddsTheRecordInactiveAndLeavesTheActiveOneAlone() {
    var roster = AgentRoster()
    roster.upsert(
      AgentRecord(
        id: "old", name: "Old", provider: "local", model: "qwen2.5:7b-instruct", skin: "default",
        skinPreference: nil, createdAt: "2026-12-23T09:00:00.000Z"))
    roster.activate("old")
    let model = AgentSetupModel(roster: roster, draft: draft(name: "Muse", skin: "hal"))
    XCTAssertTrue(model.advanceFromCreate())
    model.markAudioEcho(passed: true)
    model.markRequest(passed: true)
    let record = model.create(activate: false)
    XCTAssertEqual(record?.id, "muse")
    XCTAssertEqual(model.roster.agents.map(\.id), ["old", "muse"])
    XCTAssertEqual(model.roster.activeId, "old", "the checkbox was off — the active agent stays")
    XCTAssertEqual(model.roster.active?.name, "Old")
  }

  func testCreateWithoutActivateWorksWithNoActiveAgentAndStaysInactive() {
    let model = AgentSetupModel(roster: AgentRoster(), draft: draft(name: "Muse"))
    XCTAssertTrue(model.advanceFromCreate())
    model.markAudioEcho(passed: true)
    model.markRequest(passed: true)
    XCTAssertNotNil(model.create(activate: false))
    XCTAssertEqual(model.roster.agents.map(\.id), ["muse"])
    XCTAssertNil(model.roster.activeId)
  }

  func testCreateIsStillLockedUntilTheRequiredChecksPass() {
    let model = AgentSetupModel(roster: AgentRoster(), draft: draft(name: "Muse"))
    _ = model.makeRecord()
    XCTAssertNil(model.create(activate: false))
    XCTAssertNil(model.create(activate: true))
    XCTAssertTrue(model.roster.isEmpty)
  }

  func testStopClearsTheActiveIdAndKeepsEveryRecord() {
    let model = AgentSetupModel(roster: AgentRoster(), draft: draft(name: "Muse"))
    XCTAssertTrue(model.advanceFromCreate())
    model.markAudioEcho(passed: true)
    model.markRequest(passed: true)
    _ = model.activate()
    model.stop()
    XCTAssertNil(model.roster.activeId)
    XCTAssertEqual(model.roster.agents.map(\.id), ["muse"])
  }

  func testCommitWritesTheRosterToAgentsJson() {
    let dir = tempDir()
    let model = AgentSetupModel(roster: AgentRoster(), draft: draft(name: "Muse"))
    XCTAssertTrue(model.advanceFromCreate())
    model.markAudioEcho(passed: true)
    model.markRequest(passed: true)
    _ = model.activate()

    XCTAssertTrue(model.commit(in: dir))
    let onDisk = AgentRosterStore.read(in: dir)
    XCTAssertEqual(onDisk, model.roster)
    XCTAssertEqual(onDisk.activeId, "muse")
    XCTAssertEqual(onDisk.agents.first?.name, "Muse")
  }

  // MARK: — the pane's one-line detail

  func testRosterDetailNamesProviderModelSkinAndId() {
    let record = AgentRecord(
      id: "muse", name: "Muse", provider: "gemini", model: "gemini-2.5-flash", skin: "default",
      skinPreference: "hal", createdAt: "2026-12-23T12:00:00.000Z")
    XCTAssertEqual(record.rosterDetail, "Google Gemini · gemini-2.5-flash · skin hal · id muse")
  }

  // MARK: — the API key 

  func testLocalDraftNeverSavesAKey() {
    let draft = draft(provider: .local, apiKey: "sk-or-v1-something")
    XCTAssertNil(draft.keyKind)
    XCTAssertNil(AgentSetupModel.newAPIKey(draft: draft, saved: [:]), "Local needs no key — nothing is written")
  }

  func testACloudDraftWithAKeySavesItToApiKeysJson() {
    let dir = tempDir()
    let model = AgentSetupModel(
      roster: AgentRoster(), draft: draft(provider: .openrouter, apiKey: "  sk-or-v1-abc123  "))
    XCTAssertTrue(model.saveDraftKey(in: dir))
    XCTAssertEqual(
      ApiKeyStore.load(in: dir)[ApiKeyKind.openRouter.rawValue], "sk-or-v1-abc123", "trimmed")
    XCTAssertEqual(
      EchoModelPing.apiKey(for: .openrouter, dataDir: dir, env: [:]), "sk-or-v1-abc123",
      "the same store the Test step's ping reads")
    XCTAssertEqual(
      ApiKeyStore.state(of: .openRouter, in: dir, env: [:]), .set(masked: ApiKeyStore.mask("sk-or-v1-abc123")))
  }

  func testAGeminiDraftSavesUnderTheGeminiKeyName() {
    let dir = tempDir()
    let model = AgentSetupModel(roster: AgentRoster(), draft: draft(provider: .gemini, apiKey: "AIza-test"))
    XCTAssertTrue(model.saveDraftKey(in: dir))
    XCTAssertEqual(ApiKeyStore.load(in: dir)[ApiKeyKind.gemini.rawValue], "AIza-test")
    XCTAssertNil(ApiKeyStore.load(in: dir)[ApiKeyKind.openRouter.rawValue])
  }

  func testAnEmptyKeyFieldSavesNothingAndKeepsTheSavedKey() {
    let dir = tempDir()
    XCTAssertTrue(ApiKeyStore.set(.openRouter, value: "existing-key", in: dir))
    let model = AgentSetupModel(roster: AgentRoster(), draft: draft(provider: .openrouter, apiKey: "   "))
    XCTAssertFalse(model.saveDraftKey(in: dir))
    XCTAssertEqual(ApiKeyStore.load(in: dir)[ApiKeyKind.openRouter.rawValue], "existing-key")
  }

  func testReenteringCreateWithTheSameKeyDoesNotRewriteTheFile() {
    let draft = draft(provider: .openrouter, apiKey: "same-key")
    XCTAssertNil(
      AgentSetupModel.newAPIKey(draft: draft, saved: [ApiKeyKind.openRouter.rawValue: "same-key"]),
      "a key already saved is not written again")
    XCTAssertEqual(
      AgentSetupModel.newAPIKey(draft: draft, saved: [ApiKeyKind.openRouter.rawValue: "old-key"])?.value,
      "same-key", "a different key replaces it")
  }

  func testTheKeyNeverReachesTheRosterRecord() {
    let model = AgentSetupModel(roster: AgentRoster(), draft: draft(provider: .openrouter, apiKey: "secret"))
    XCTAssertTrue(model.advanceFromCreate())
    model.markAudioEcho(passed: true)
    model.markRequest(passed: true)
    _ = model.activate()
    let record = model.roster.active
    XCTAssertEqual(record?.provider, "openrouter")
    XCTAssertFalse(
      String(describing: record).contains("secret"), "the key belongs in api-keys.json, not agents.json")
  }

  // MARK: — a custom key for this agent 

  func testCustomKeyChoiceSavesUnderTheAgentIdAndLeavesTheSystemKeyAlone() {
    let dir = tempDir()
    XCTAssertTrue(ApiKeyStore.set(.openRouter, value: "system-key", in: dir))
    let model = AgentSetupModel(
      roster: AgentRoster(),
      draft: draft(provider: .openrouter, apiKey: "  sk-or-agent  ", keyChoice: .custom))
    XCTAssertTrue(model.saveDraftKey(in: dir))
    XCTAssertEqual(model.resolvedAgentId, "muse")
    XCTAssertEqual(AgentKeyStore.key(for: "muse", in: dir), "sk-or-agent", "trimmed, under the roster id")
    XCTAssertEqual(
      ApiKeyStore.load(in: dir)[ApiKeyKind.openRouter.rawValue], "system-key",
      "a custom key never overwrites the system key")
    XCTAssertTrue(model.advanceFromCreate())
    XCTAssertEqual(model.record?.id, "muse", "the record takes the same id the key was stored under")
    XCTAssertEqual(
      EchoModelPing.apiKey(for: .openrouter, dataDir: dir, agentId: "muse", env: [:]), "sk-or-agent",
      "the Test step's ping reads the agent's own key")
    XCTAssertEqual(
      EchoModelPing.apiKey(for: .openrouter, dataDir: dir, env: [:]), "system-key",
      "without the agent id the system key still answers")
    XCTAssertEqual(model.keyFileURL(in: dir).lastPathComponent, AgentKeyStore.fileName)
  }

  func testACustomKeyIsOnlyHandedToItsOwnKind() {
    let dir = tempDir()
    XCTAssertTrue(AgentKeyStore.set(.openRouter, value: "sk-or-agent", for: "muse", in: dir))
    XCTAssertNil(
      EchoModelPing.apiKey(for: .gemini, dataDir: dir, agentId: "muse", env: [:]),
      "an OpenRouter key is never handed to Gemini")
  }

  func testAgentKeyStoreRoundTripOwnerOnlyAndRemoval() {
    let dir = tempDir()
    XCTAssertFalse(AgentKeyStore.set(.openRouter, value: "   ", for: "muse", in: dir), "blank refused")
    XCTAssertTrue(AgentKeyStore.set(.openRouter, value: "sk-or-agent", for: "muse", in: dir))
    XCTAssertEqual(AgentKeyStore.entry(for: "muse", in: dir)?.kind, "OPENROUTER_API_KEY")
    let attrs = try? FileManager.default.attributesOfItem(atPath: AgentKeyStore.fileURL(in: dir).path)
    XCTAssertEqual((attrs?[.posixPermissions] as? NSNumber)?.intValue, 0o600, "owner-only")
    XCTAssertTrue(AgentKeyStore.remove(for: "muse", in: dir))
    XCTAssertNil(AgentKeyStore.key(for: "muse", in: dir))
    XCTAssertFalse(AgentKeyStore.remove(for: "muse", in: dir), "removing nothing is a no-op")
  }

  func testACustomKeyNeverReachesTheRosterRecordOrTheSystemStore() {
    let dir = tempDir()
    let model = AgentSetupModel(
      roster: AgentRoster(), draft: draft(provider: .openrouter, apiKey: "secret-custom", keyChoice: .custom))
    XCTAssertTrue(model.saveDraftKey(in: dir))
    XCTAssertTrue(model.advanceFromCreate())
    model.markAudioEcho(passed: true)
    model.markRequest(passed: true)
    XCTAssertTrue(model.commit(in: dir))
    let agents = (try? String(contentsOf: AgentRosterStore.path(in: dir), encoding: .utf8)) ?? ""
    XCTAssertFalse(agents.contains("secret-custom"), "the custom key lives in agent-keys.json, never agents.json")
    XCTAssertTrue(ApiKeyStore.load(in: dir).isEmpty, "the system key store is untouched")
  }

  // MARK: — the Edit screen 

  private func existingRecord(
    id: String = "muse", name: String = "Muse", provider: String = "local",
    model: String = "qwen2.5:7b-instruct", skin: String = "default",
    skinPreference: String? = nil, shellAccess: Bool? = nil
  ) -> AgentRecord {
    AgentRecord(
      id: id, name: name, provider: provider, model: model, skin: skin,
      skinPreference: skinPreference, createdAt: "2026-12-23T12:00:00.000Z",
      shellAccess: shellAccess)
  }

  func testEditDraftPrefillsNameProviderModelAndEffectiveSkin() {
    let record = existingRecord(
      provider: "gemini", model: "gemini-2.5-pro", skin: "default", skinPreference: "hal")
    let d = AgentSetupModel.draft(for: record)
    XCTAssertEqual(d.name, "Muse")
    XCTAssertEqual(d.provider, .gemini)
    XCTAssertEqual(d.model, "gemini-2.5-pro")
    XCTAssertEqual(d.skin, "hal", "the skin the suit wears (the preference) is what the page shows")
    XCTAssertEqual(d.apiKey, "", "the key field is never prefilled")
    XCTAssertEqual(d.keyChoice, .system)
  }

  func testEditUpdatesTheRecordInPlaceAndKeepsItsIdentity() {
    var roster = AgentRoster()
    let muse = existingRecord(shellAccess: true)
    roster.upsert(muse)
    roster.upsert(existingRecord(id: "old", name: "Old"))
    roster.activate("old")

    let draft = AgentSetupDraft(
      name: "Muse", provider: .openrouter, model: "openrouter/auto", skin: "hal")
    let model = AgentSetupModel(roster: roster, draft: draft, editing: muse)
    XCTAssertTrue(model.isEditing)
    XCTAssertTrue(model.advanceFromCreate())
    model.markRequest(passed: true)
    let updated = model.create(activate: false)

    XCTAssertEqual(updated?.id, "muse", "same id — the record is replaced, never re-created")
    XCTAssertEqual(updated?.name, "Muse")
    XCTAssertEqual(updated?.provider, "openrouter")
    XCTAssertEqual(updated?.model, "openrouter/auto")
    XCTAssertEqual(updated?.skin, "hal")
    XCTAssertEqual(updated?.createdAt, "2026-12-23T12:00:00.000Z", "createdAt survives the edit")
    XCTAssertEqual(updated?.shellEnabled, true, "the shell switch survives the edit")
    XCTAssertEqual(model.roster.agents.map(\.id), ["muse", "old"], "no record added, order kept")
    XCTAssertEqual(model.roster.activeId, "old", "editing never changes which agent is active")
  }

  func testEditRenamingTheAgentKeepsItsId() {
    var roster = AgentRoster()
    let muse = existingRecord()
    roster.upsert(muse)
    let model = AgentSetupModel(
      roster: roster, draft: AgentSetupDraft(name: "Muse Two", provider: .local, model: "m"),
      editing: muse)
    XCTAssertTrue(model.advanceFromCreate())
    model.markRequest(passed: true)
    let updated = model.create(activate: false)
    XCTAssertEqual(updated?.id, "muse")
    XCTAssertEqual(updated?.name, "Muse Two")
    XCTAssertEqual(model.roster.agents.map(\.id), ["muse"], "a rename does not mint a second record")
  }

  func testEditClearsTheSkinPreferenceSoThePickedSkinIsWhatTheSuitWears() {
    var roster = AgentRoster()
    let muse = existingRecord(skin: "default", skinPreference: "hal")
    roster.upsert(muse)
    let model = AgentSetupModel(
      roster: roster, draft: AgentSetupDraft(name: "Muse", provider: .local, model: "m", skin: "b13"),
      editing: muse)
    XCTAssertTrue(model.advanceFromCreate())
    model.markRequest(passed: true)
    let updated = model.create(activate: false)
    XCTAssertEqual(updated?.skin, "b13")
    XCTAssertNil(updated?.skinPreference)
    XCTAssertEqual(updated?.effectiveSkin, "b13")
  }

  func testEditIsStillGatedAndNeverAddsAMissingRecord() {
    var roster = AgentRoster()
    let muse = existingRecord()
    roster.upsert(muse)
    let model = AgentSetupModel(roster: roster, draft: draft(name: "Muse"), editing: muse)
    XCTAssertNil(model.create(activate: false), "the connection test still gates the save")
    XCTAssertEqual(model.roster, roster)

    var absent = AgentRoster()
    XCTAssertFalse(absent.update(muse), "update refuses a record that is not on the roster")
    XCTAssertTrue(absent.isEmpty)
  }

  func testAnActiveEditedAgentStaysActiveAndCarriesItsNewProvider() {
    var roster = AgentRoster()
    let muse = existingRecord()
    roster.upsert(muse)
    roster.activate("muse")
    let model = AgentSetupModel(
      roster: roster, draft: AgentSetupDraft(name: "Muse", provider: .openai, model: "gpt-x"),
      editing: muse)
    XCTAssertTrue(model.advanceFromCreate())
    model.markRequest(passed: true)
    _ = model.create(activate: false)
    XCTAssertEqual(model.roster.activeId, "muse")
    XCTAssertEqual(model.roster.active?.provider, "openai")
    XCTAssertEqual(model.roster.active?.model, "gpt-x")
  }

  // The vision check: an edited agent's custom key must be read under the
  // record's OWN id, never under the fresh unique slug (`muse-2`) the roster would mint.
  func testEditReadsAndSavesTheCustomKeyUnderTheRecordsOwnId() {
    let dir = tempDir()
    var roster = AgentRoster()
    let muse = existingRecord(provider: "openrouter", model: "openrouter/auto")
    roster.upsert(muse)
    XCTAssertTrue(AgentKeyStore.set(.openRouter, value: "sk-or-agent", for: "muse", in: dir))
    let model = AgentSetupModel(
      roster: roster, draft: AgentSetupModel.draft(for: muse, keyChoice: .custom), editing: muse)
    XCTAssertEqual(model.resolvedAgentId, "muse", "editing never invents a muse-2 id")
    XCTAssertEqual(model.draftAgentId, "muse")
    XCTAssertEqual(
      EchoModelPing.apiKey(for: .openrouter, dataDir: dir, agentId: model.draftAgentId, env: [:]),
      "sk-or-agent", "the Look-at-the-screen ping finds the saved custom key while editing")
    model.draft.apiKey = "sk-or-new"
    XCTAssertTrue(model.saveDraftKey(in: dir), "a replacement key typed on the edit page saves")
    XCTAssertEqual(AgentKeyStore.key(for: "muse", in: dir), "sk-or-new")
    XCTAssertNil(AgentKeyStore.key(for: "muse-2", in: dir), "no phantom id entry")
  }

  // MARK: — the step strip

  func testStepsChainCreateTestActivate() {
    XCTAssertEqual(AgentSetupStep.allCases.map(\.title), ["Create", "Test", "Activate"])
    XCTAssertEqual(AgentSetupStep.create.next, .test)
    XCTAssertEqual(AgentSetupStep.test.next, .activate)
    XCTAssertNil(AgentSetupStep.activate.next)
    XCTAssertNil(AgentSetupStep.create.previous)
    XCTAssertEqual(AgentSetupStep.activate.previous, .test)
  }
}
