import AppKit
import XCTest
@testable import SkysuitApp

/// the New agent page's order is name → provider → provider key →
/// model → test, its skin picker shows each skin's own menubar glyph (not a colour swatch), and
/// the footer is Cancel / "Activate the agent right away" checkbox / Create.
final class AgentSetupPageTests: XCTestCase {
  private func skin(_ id: String, _ name: String) -> SkinManifest {
    SkinManifest(
      id: id, name: name, version: "0.0.1", description: nil, palette: [:],
      states: nil, actions: nil, behaviours: nil, voice: nil)
  }

  private func allViews(_ view: NSView) -> [NSView] {
    var out: [NSView] = [view]
    for sub in view.subviews { out.append(contentsOf: allViews(sub)) }
    return out
  }

  /// Select a provider on the New agent page's segmented row (the Provider card).
  private func pickProvider(_ preset: ModelProviderPreset, in window: NSWindow) {
    guard let content = window.contentView,
      let seg = allViews(content).compactMap({ $0 as? TileSegmentedControl }).first,
      let index = ModelProviderPreset.allCases.firstIndex(of: preset)
    else { return XCTFail("no provider segmented control") }
    seg.choose(index)
  }

  private func makePage() -> (AgentSetupWindowController, NSWindow, NSView) {
    _ = NSApplication.shared
    let root = FileManager.default.temporaryDirectory
      .appendingPathComponent("skysuit-agent-page-\(UUID().uuidString)", isDirectory: true)
    try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let skins = [skin("default", "Default"), skin("hal", "HAL 9000"), skin("b13", "B13")]
    let controller = AgentSetupWindowController(
      root: root, roster: AgentRoster(), skinPool: { skins })
    guard let window = controller.windowForTesting(), let content = window.contentView else {
      fatalError("the New agent page did not build")
    }
    content.layoutSubtreeIfNeeded()
    return (controller, window, content)
  }

  func testThePageOrdersProviderKeyModelThenTest() {
    let (_, window, _) = makePage()
    defer { window.close() }
    // A cloud provider — Local needs no key line, so pick OpenRouter and let the page rebuild.
    pickProvider(.openrouter, in: window)
    guard let content = window.contentView else { return XCTFail("no content view") }
    content.layoutSubtreeIfNeeded()
    let views = allViews(content)
    guard let combo = views.compactMap({ $0 as? NSComboBox }).first,
      let key = views.compactMap({ $0 as? NSSecureTextField }).first,
      let test = views.compactMap({ $0 as? NSButton }).first(where: { $0.title == "Run Test" })
    else {
      return XCTFail("model combo, key field or Run Test button missing on the cloud page")
    }
    guard let seg = views.compactMap({ $0 as? TileSegmentedControl }).first else {
      return XCTFail("no provider segmented control after the rebuild")
    }
    let popupY = seg.convert(seg.bounds, to: content).midY
    let keyY = key.convert(key.bounds, to: content).midY
    let comboY = combo.convert(combo.bounds, to: content).midY
    let testY = test.convert(test.bounds, to: content).midY
    // AppKit's origin is bottom-left: a control HIGHER on the page has a larger y.
    XCTAssertGreaterThan(popupY, keyY, "the provider comes above the provider key")
    XCTAssertGreaterThan(keyY, comboY, "the provider key comes above the model")
    XCTAssertGreaterThan(comboY, testY, "the model comes above the test")
  }

  /// (design: gpt-5.4-image-2 · direction 3): a five-step sidebar on the left —
  /// Provider · API Key · Model · Test · Create — and the main pane set in cards.
  func testTheStepSidebarListsTheFiveSteps() {
    let (_, window, content) = makePage()
    defer { window.close() }
    let texts = allViews(content).compactMap { $0 as? NSTextField }.map(\.stringValue)
    for step in ["Provider", "API Key", "Model", "Test", "Create"] {
      XCTAssertTrue(texts.contains(step), "the step sidebar lists \(step)")
    }
    let seg = allViews(content).compactMap { $0 as? TileSegmentedControl }.first
    XCTAssertNotNil(seg, "the Provider card carries the provider segments")
    XCTAssertEqual(seg?.segmentCount, ModelProviderPreset.allCases.count)
  }

  func testTheFooterCarriesTheActivateCheckboxAndACreateButton() {
    let (_, window, content) = makePage()
    defer { window.close() }
    let views = allViews(content)
    let checkbox = views.compactMap({ $0 as? NSButton }).first {
      $0.title == "Make this my active agent now"
    }
    XCTAssertNotNil(checkbox, "the Make this my active agent now checkbox is on the page")
    XCTAssertEqual(checkbox?.state, .on, "creating activates by default (today's behaviour)")
    let create = views.compactMap({ $0 as? NSButton }).first { $0.title == "Create Agent" }
    XCTAssertNotNil(create, "the primary button reads Create Agent")
    XCTAssertNil(
      views.compactMap({ $0 as? NSButton }).first { $0.title == "Activate & switch to" },
      "the old Activate & switch to button is gone")
  }

  func testTheSkinPickerShowsEachSkinsGlyphNotAColourSwatch() {
    let (_, window, content) = makePage()
    defer { window.close() }
    let tiles = allViews(content).compactMap { $0 as? SkinGlyphButton }
    XCTAssertEqual(tiles.count, 3, "one tile per skin in the pool")
    for tile in tiles {
      XCTAssertNotNil(tile.image, "each tile carries the skin's own glyph image")
    }
  }

  /// the API key box has a Paste button — one click puts the clipboard's key in
  /// the field and selects "Use a key for this agent".
  func testTheKeyFieldHasAPasteButtonThatFillsItAndSelectsTheAgentKey() throws {
    let (_, window, _) = makePage()
    defer { window.close() }
    pickProvider(.openrouter, in: window)
    guard let content = window.contentView else { return XCTFail("no content view") }
    content.layoutSubtreeIfNeeded()
    let paste = try XCTUnwrap(
      allViews(content).compactMap({ $0 as? NSButton }).first {
        $0.title == "Paste from Clipboard"
      },
      "the Paste from Clipboard button sits in the API key box")

    let board = NSPasteboard.general
    let saved = board.string(forType: .string)
    board.clearContents()
    board.setString("  sk-or-v1-pasted-key\n", forType: .string)
    defer {
      board.clearContents()
      if let saved { board.setString(saved, forType: .string) }
    }

    paste.performClick(nil)
    guard let now = window.contentView else { return XCTFail("no content view after Paste") }
    now.layoutSubtreeIfNeeded()
    let field = try XCTUnwrap(allViews(now).compactMap({ $0 as? NSSecureTextField }).first)
    XCTAssertEqual(field.stringValue, "sk-or-v1-pasted-key", "Paste fills the key field (trimmed)")
    XCTAssertTrue(field.isEnabled, "the field is enabled once the pasted key selects the agent key")
    let custom = allViews(now).compactMap({ $0 as? NSButton }).first {
      $0.title == "Use a key for this agent"
    }
    XCTAssertEqual(custom?.state, .on, "Paste selects 'Use a key for this agent'")
  }

  /// the card column is taller than the window, so the content section scrolls
  /// inside the main pane while the step sidebar and the action bar stay put.
  func testTheContentSectionScrollsAndTheActionBarStaysPut() throws {
    let (_, window, content) = makePage()
    defer { window.close() }
    content.layoutSubtreeIfNeeded()
    let views = allViews(content)
    let scroll = try XCTUnwrap(
      views.compactMap({ $0 as? NSScrollView }).first, "the content section scrolls")
    XCTAssertTrue(scroll.hasVerticalScroller, "the content scroll view scrolls vertically")
    let doc = try XCTUnwrap(scroll.documentView, "the scroll view carries the card column")
    scroll.layoutSubtreeIfNeeded()

    let docViews = allViews(doc)
    XCTAssertTrue(
      docViews.compactMap({ $0 as? NSButton }).contains { $0.title == "Run Test" },
      "the cards live inside the scroll view")
    let create = try XCTUnwrap(
      views.compactMap({ $0 as? NSButton }).first { $0.title == "Create Agent" })
    XCTAssertFalse(
      docViews.contains(create), "Create Agent stays pinned below the scrolling content")
    let docHeight = doc.frame.height
    let visible = scroll.contentView.bounds.height
    XCTAssertGreaterThan(visible, 0, "the scroll view has a visible height")
    XCTAssertGreaterThan(
      docHeight, visible, "the card column is taller than the visible pane, so it scrolls")
    // The sidebar sits outside the scroll view (it stays on screen while the cards scroll).
    let stepLabels = views.compactMap({ $0 as? NSTextField }).filter {
      $0.stringValue == "API Key"
    }
    XCTAssertTrue(
      stepLabels.contains { !docViews.contains($0) },
      "the step sidebar is not inside the scroll view")
    let cardTitle = views.compactMap({ $0 as? NSTextField }).filter {
      $0.stringValue == "Connection Test"
    }
    XCTAssertTrue(
      cardTitle.contains { docViews.contains($0) },
      "the Connection Test card is inside the scroll view")
  }

  // MARK: the Edit screen 

  /// A page opened on an existing record (Edit Agent…): a temp root with a config so
  /// `SkysuitPaths.dataDir` never falls through to the user's own ~/.skysuit.
  private func makeEditPage(record: AgentRecord) -> (
    AgentSetupWindowController, NSWindow, NSView, URL
  ) {
    _ = NSApplication.shared
    let root = FileManager.default.temporaryDirectory
      .appendingPathComponent("skysuit-agent-edit-\(UUID().uuidString)", isDirectory: true)
    try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let configDir = root.appendingPathComponent("config", isDirectory: true)
    try? FileManager.default.createDirectory(at: configDir, withIntermediateDirectories: true)
    try? #"{"preset":"local"}"#.write(
      to: configDir.appendingPathComponent("skysuit.config.json"), atomically: true, encoding: .utf8)
    var roster = AgentRoster()
    roster.upsert(record)
    AgentRosterStore.write(roster, in: SkysuitPaths.dataDir(root: root))
    let skins = [skin("default", "Default"), skin("hal", "HAL 9000"), skin("b13", "B13")]
    let controller = AgentSetupWindowController(
      root: root, roster: roster, skinPool: { skins }, editing: record)
    guard let window = controller.windowForTesting(), let content = window.contentView else {
      fatalError("the Edit agent page did not build")
    }
    content.layoutSubtreeIfNeeded()
    return (controller, window, content, root)
  }

  func testTheEditPageOpensPrefilledFromTheRecordAndReadsSaveChanges() throws {
    let record = AgentRecord(
      id: "muse", name: "Muse", provider: "gemini", model: "gemini-2.5-pro", skin: "default",
      skinPreference: "hal", createdAt: "2026-12-23T12:00:00.000Z")
    let (_, window, content, _) = makeEditPage(record: record)
    defer { window.close() }
    XCTAssertEqual(window.title, "Edit Agent")
    let texts = allViews(content).compactMap { $0 as? NSTextField }.map(\.stringValue)
    XCTAssertTrue(texts.contains("Edit Agent"), "the page heading reads Edit Agent")
    let editable = allViews(content).compactMap { $0 as? NSTextField }.first { $0.isEditable }
    XCTAssertEqual(editable?.stringValue, "Muse", "the name field is prefilled from the record")
    let combo = try XCTUnwrap(allViews(content).compactMap { $0 as? NSComboBox }.first)
    XCTAssertEqual(combo.stringValue, "gemini-2.5-pro", "the model field is prefilled from the record")
    let seg = try XCTUnwrap(allViews(content).compactMap { $0 as? TileSegmentedControl }.first)
    XCTAssertEqual(
      ModelProviderPreset.allCases[seg.selectedSegment], .gemini,
      "the provider row opens on the record's provider")
    let buttons = allViews(content).compactMap { $0 as? NSButton }
    XCTAssertNotNil(buttons.first { $0.title == "Save Changes" }, "the primary reads Save Changes")
    XCTAssertNil(buttons.first { $0.title == "Create Agent" }, "the Create label is gone on edit")
    let checkbox = buttons.first { $0.title == "Make this my active agent now" }
    XCTAssertEqual(checkbox?.isHidden, true, "editing does not activate — the checkbox is hidden")
  }

  func testSaveChangesUpdatesTheRecordInPlaceOnDisk() throws {
    let record = AgentRecord(
      id: "muse", name: "Muse", provider: "local", model: "qwen2.5:7b-instruct", skin: "default",
      skinPreference: nil, createdAt: "2026-12-23T12:00:00.000Z")
    let (_, window, content, root) = makeEditPage(record: record)
    defer { window.close() }
    // rename + change the skin on the prefilled page (provider and model did not change, so the
    // saved configuration stands and Save is already enabled)
    let nameField = try XCTUnwrap(
      allViews(content).compactMap { $0 as? NSTextField }.first { $0.isEditable })
    nameField.stringValue = "Muse Prime"
    let b13 = try XCTUnwrap(
      allViews(content).compactMap { $0 as? SkinGlyphButton }.first { $0.toolTip == "B13" })
    b13.performClick(nil)
    guard let content2 = window.contentView else {
      return XCTFail("no content view after the skin pick")
    }
    content2.layoutSubtreeIfNeeded()
    let save = try XCTUnwrap(
      allViews(content2).compactMap { $0 as? NSButton }.first { $0.title == "Save Changes" })
    XCTAssertTrue(save.isEnabled, "the saved configuration keeps Save enabled")
    save.performClick(nil)

    let onDisk = AgentRosterStore.read(in: SkysuitPaths.dataDir(root: root))
    XCTAssertEqual(onDisk.agents.count, 1, "editing never adds a record")
    XCTAssertEqual(onDisk.agents.first?.id, "muse", "same id")
    XCTAssertEqual(onDisk.agents.first?.name, "Muse Prime")
    XCTAssertEqual(onDisk.agents.first?.skin, "b13")
    XCTAssertEqual(onDisk.agents.first?.createdAt, "2026-12-23T12:00:00.000Z")
  }

  func testTheAgentsPaneRowOffersEditAndHandsTheRecordBack() throws {
    _ = NSApplication.shared
    let root = FileManager.default.temporaryDirectory
      .appendingPathComponent("skysuit-agents-pane-\(UUID().uuidString)", isDirectory: true)
    try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let configDir = root.appendingPathComponent("config", isDirectory: true)
    try? FileManager.default.createDirectory(at: configDir, withIntermediateDirectories: true)
    try? #"{"preset":"local"}"#.write(
      to: configDir.appendingPathComponent("skysuit.config.json"), atomically: true, encoding: .utf8)
    let record = AgentRecord(
      id: "muse", name: "Muse", provider: "local", model: "qwen2.5:7b-instruct", skin: "default",
      skinPreference: nil, createdAt: "2026-12-23T12:00:00.000Z")
    var roster = AgentRoster()
    roster.upsert(record)
    AgentRosterStore.write(roster, in: SkysuitPaths.dataDir(root: root))

    let pane = AgentsPaneController(root: root)
    var handed: (AgentRoster, AgentRecord)?
    pane.onEditAgent = { roster, record in handed = (roster, record) }
    let view = pane.makeView()
    view.layoutSubtreeIfNeeded()
    let edit = try XCTUnwrap(
      allViews(view).compactMap { $0 as? NSButton }.first { $0.title == "Edit…" },
      "the row carries an Edit… button")
    edit.performClick(nil)
    XCTAssertEqual(handed?.1.id, "muse")
    XCTAssertEqual(handed?.0.agents.map(\.id), ["muse"])
  }

  // MARK: the audio echo gate + Set up audio stack 

  private func makePage(probe: @escaping (String, Int) -> Bool) -> (
    AgentSetupWindowController, NSWindow, NSView
  ) {
    _ = NSApplication.shared
    let root = FileManager.default.temporaryDirectory
      .appendingPathComponent("skysuit-agent-page-\(UUID().uuidString)", isDirectory: true)
    try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    // Isolate the ASR config from the user's ~/.skysuit: no audio.asr block -> the local
    // endpoint fallback (127.0.0.1:8001), so the probe alone decides readiness.
    let configDir = root.appendingPathComponent("config", isDirectory: true)
    try? FileManager.default.createDirectory(at: configDir, withIntermediateDirectories: true)
    try? #"{"preset":"local"}"#.write(
      to: configDir.appendingPathComponent("skysuit.config.json"), atomically: true, encoding: .utf8)
    let skins = [skin("default", "Default"), skin("hal", "HAL 9000"), skin("b13", "B13")]
    let controller = AgentSetupWindowController(
      root: root, roster: AgentRoster(), skinPool: { skins })
    controller.portProbe = probe
    guard let window = controller.windowForTesting(), let content = window.contentView else {
      fatalError("the New agent page did not build")
    }
    content.layoutSubtreeIfNeeded()
    return (controller, window, content)
  }

  func testAudioEchoIsGatedUntilTheAsrIsUpAndOffersSetUpAudioStack() throws {
    let (_, window, content) = makePage(probe: { _, _ in false })
    defer { window.close() }
    let buttons = allViews(content).compactMap { $0 as? NSButton }
    let hold = try XCTUnwrap(buttons.first { $0.title == "Hold to say a phrase" })
    let setup = try XCTUnwrap(buttons.first { $0.title == "Set up audio stack…" })
    XCTAssertFalse(hold.isEnabled, "the echo test must not run before the ASR is up")
    XCTAssertFalse(setup.isHidden, "the page offers Set up audio stack while the ASR is not ready")
    let texts = allViews(content).compactMap { $0 as? NSTextField }.map(\.stringValue)
    XCTAssertTrue(
      texts.contains { $0.contains("ASR not ready") && $0.contains("127.0.0.1:8001") },
      "the status names the server that is not up")
  }

  func testAudioEchoUnlocksOnceTheAsrAnswersAndKeepsTheAudioStackButton() throws {
    let (_, window, content) = makePage(probe: { _, _ in true })
    defer { window.close() }
    let buttons = allViews(content).compactMap { $0 as? NSButton }
    let hold = try XCTUnwrap(buttons.first { $0.title == "Hold to say a phrase" })
    let setup = try XCTUnwrap(buttons.first { $0.title == "Set up audio stack…" })
    XCTAssertTrue(hold.isEnabled, "the echo test unlocks when the ASR answers")
    // the button opens the Audio stack wizard (setup + test), so it is
    // offered whether or not the ASR is already up.
    XCTAssertFalse(setup.isHidden, "the Audio stack wizard stays reachable once the ASR is up")
  }
}
