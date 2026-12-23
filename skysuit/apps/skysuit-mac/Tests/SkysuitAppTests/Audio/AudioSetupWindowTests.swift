import AppKit
import XCTest
@testable import SkysuitApp

/// the Audio stack setup + test wizard —
/// its own non-modal window with three stages (Speech in · Echo test · Voice out), each
/// carrying its own Operate and Verify buttons.
final class AudioSetupWindowTests: XCTestCase {
  private func allViews(_ view: NSView) -> [NSView] {
    var out: [NSView] = [view]
    for sub in view.subviews { out.append(contentsOf: allViews(sub)) }
    return out
  }

  private func makeWindow(probe: @escaping (String, Int) -> Bool) -> (
    AudioSetupWindowController, NSWindow, NSView
  ) {
    _ = NSApplication.shared
    let root = FileManager.default.temporaryDirectory
      .appendingPathComponent("skysuit-audio-stack-\(UUID().uuidString)", isDirectory: true)
    try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    // Isolate the ASR config from the user's ~/.skysuit: no audio.asr block -> the local
    // endpoint fallback (127.0.0.1:8001), so the probe alone decides readiness.
    let configDir = root.appendingPathComponent("config", isDirectory: true)
    try? FileManager.default.createDirectory(at: configDir, withIntermediateDirectories: true)
    try? #"{"preset":"local"}"#.write(
      to: configDir.appendingPathComponent("skysuit.config.json"), atomically: true, encoding: .utf8)
    let controller = AudioSetupWindowController(root: root)
    controller.portProbe = probe
    guard let window = controller.windowForTesting(), let content = window.contentView else {
      fatalError("the Audio stack window did not build")
    }
    content.layoutSubtreeIfNeeded()
    return (controller, window, content)
  }

  func testTheWindowCarriesTheThreeStagesAndTheirOperateAndVerifyButtons() throws {
    let (_, window, content) = makeWindow(probe: { _, _ in false })
    defer { window.close() }
    let titles = allViews(content).compactMap { $0 as? NSTextField }.map(\.stringValue)
    XCTAssertTrue(titles.contains { $0.contains("Speech in — Whisper") }, "stage 1 is on the page")
    XCTAssertTrue(titles.contains { $0.contains("Echo test") }, "stage 2 is on the page")
    XCTAssertTrue(titles.contains { $0.contains("Voice out — Piper") }, "stage 3 is on the page")
    let buttons = allViews(content).compactMap { $0 as? NSButton }.map(\.title)
    for title in [
      "Install Whisper small", "Verify ASR", "Hold to say a phrase", "Install voices",
      "Say a test line",
    ] {
      XCTAssertTrue(buttons.contains(title), "missing button: \(title)")
    }
  }

  func testTheEchoTestIsGatedAndTheSpeechInStageNamesTheDownServer() throws {
    let (_, window, content) = makeWindow(probe: { _, _ in false })
    defer { window.close() }
    let buttons = allViews(content).compactMap { $0 as? NSButton }
    let hold = try XCTUnwrap(buttons.first { $0.title == "Hold to say a phrase" })
    XCTAssertFalse(hold.isEnabled, "the echo test must not run before the ASR is up")
    let texts = allViews(content).compactMap { $0 as? NSTextField }.map(\.stringValue)
    XCTAssertTrue(
      texts.contains { $0.contains("ASR not ready") && $0.contains("127.0.0.1:8001") },
      "the status names the server that is not up")
  }

  func testTheEchoTestUnlocksWhenTheAsrAnswers() throws {
    let (_, window, content) = makeWindow(probe: { _, _ in true })
    defer { window.close() }
    let buttons = allViews(content).compactMap { $0 as? NSButton }
    let hold = try XCTUnwrap(buttons.first { $0.title == "Hold to say a phrase" })
    XCTAssertTrue(hold.isEnabled, "the echo test unlocks when the ASR answers")
    let texts = allViews(content).compactMap { $0 as? NSTextField }.map(\.stringValue)
    XCTAssertTrue(texts.contains { $0.contains("Speech in — ready") }, "stage 1 reports ready")
  }
}

// — the spoken-language checkboxes write audio.asr.languages 
extension AudioSetupWindowTests {
  private func makeLanguageWindow(config: String) -> (AudioSetupWindowController, NSWindow, NSView, URL) {
    _ = NSApplication.shared
    let root = FileManager.default.temporaryDirectory
      .appendingPathComponent("skysuit-audio-lang-\(UUID().uuidString)", isDirectory: true)
    let configDir = root.appendingPathComponent("config", isDirectory: true)
    try? FileManager.default.createDirectory(at: configDir, withIntermediateDirectories: true)
    try? config.write(
      to: configDir.appendingPathComponent("skysuit.config.json"), atomically: true, encoding: .utf8)
    let controller = AudioSetupWindowController(root: root)
    controller.portProbe = { _, _ in true }
    guard let window = controller.windowForTesting(), let content = window.contentView else {
      fatalError("the Audio stack window did not build")
    }
    content.layoutSubtreeIfNeeded()
    return (controller, window, content, root)
  }

  func testStage1CarriesTheSpokenLanguageCheckboxesAndTicksTheSavedOnes() throws {
    let (_, window, content, _) = makeLanguageWindow(
      config: #"{"preset":"local","audio":{"asr":{"engine":"whisper-cli","modelPath":"./m.bin","language":"auto","languages":["he"]}}}"#)
    defer { window.close() }
    let boxes = content.subviewsRecursive().compactMap { $0 as? NSButton }.filter {
      $0.title == "English" || $0.title == "Hebrew"
    }
    XCTAssertEqual(boxes.map(\.title).sorted(), ["English", "Hebrew"])
    let hebrew = try XCTUnwrap(boxes.first { $0.title == "Hebrew" })
    let english = try XCTUnwrap(boxes.first { $0.title == "English" })
    XCTAssertEqual(hebrew.state, .on, "the saved language is ticked")
    XCTAssertEqual(english.state, .off)
    let texts = content.subviewsRecursive().compactMap { $0 as? NSTextField }.map(\.stringValue)
    XCTAssertTrue(texts.contains { $0.contains("Accepting: Hebrew") })
  }

  func testTickingALanguageWritesAsrLanguagesIntoTheConfig() throws {
    let (controller, window, content, root) = makeLanguageWindow(config: #"{"preset":"local"}"#)
    defer { window.close() }
    let boxes = content.subviewsRecursive().compactMap { $0 as? NSButton }.filter {
      $0.title == "English" || $0.title == "Hebrew"
    }
    let english = try XCTUnwrap(boxes.first { $0.title == "English" })
    let hebrew = try XCTUnwrap(boxes.first { $0.title == "Hebrew" })
    english.performClick(nil)
    XCTAssertEqual(english.state, .on, "a click ticks the checkbox")
    XCTAssertEqual(EchoAsrConfig.read(root: root).languages, ["en"])
    hebrew.performClick(nil)
    XCTAssertEqual(EchoAsrConfig.read(root: root).languages, ["en", "he"], "both ticked → both saved")
    let texts = content.subviewsRecursive().compactMap { $0 as? NSTextField }.map(\.stringValue)
    XCTAssertTrue(texts.contains { $0.contains("Accepting: English, Hebrew") })
    // untick both → the constraint goes away (auto-detect)
    english.performClick(nil)
    hebrew.performClick(nil)
    XCTAssertEqual(EchoAsrConfig.read(root: root).languages, [])
    _ = controller
  }
}

// — the callout-word card 
extension AudioSetupWindowTests {
  private func makeCalloutWindow(config: String, roster: String? = nil) -> (
    AudioSetupWindowController, NSWindow, NSView, URL
  ) {
    _ = NSApplication.shared
    let root = FileManager.default.temporaryDirectory
      .appendingPathComponent("skysuit-audio-callout-\(UUID().uuidString)", isDirectory: true)
    let configDir = root.appendingPathComponent("config", isDirectory: true)
    try? FileManager.default.createDirectory(at: configDir, withIntermediateDirectories: true)
    try? config.write(
      to: configDir.appendingPathComponent("skysuit.config.json"), atomically: true, encoding: .utf8)
    if let roster {
      let dataDir = root.appendingPathComponent("data", isDirectory: true)
      try? FileManager.default.createDirectory(at: dataDir, withIntermediateDirectories: true)
      try? roster.write(
        to: dataDir.appendingPathComponent("agents.json"), atomically: true, encoding: .utf8)
    }
    let controller = AudioSetupWindowController(root: root)
    controller.portProbe = { _, _ in true }
    guard let window = controller.windowForTesting(), let content = window.contentView else {
      fatalError("the Audio stack window did not build")
    }
    content.layoutSubtreeIfNeeded()
    return (controller, window, content, root)
  }

  func testTheCalloutWordCardIsOnTheAudioWindowAndNamesTheAddressedNames() throws {
    let (_, window, content, _) = makeCalloutWindow(
      config: #"{"preset":"local","identity":{"name":"Skysuit"}}"#,
      roster: #"{"active":"a1","agents":[{"id":"a1","name":"charlie","provider":"local","model":"m","skin":"default","createdAt":"2026-12-25T00:00:00Z"}]}"#)
    defer { window.close() }
    let texts = content.subviewsRecursive().compactMap { $0 as? NSTextField }.map(\.stringValue)
    XCTAssertTrue(texts.contains { $0.contains("4 · Callout word") }, "stage 4 is on the page")
    XCTAssertTrue(texts.contains { $0.contains("identity.name") && $0.contains("callout word") },
                  "the card explains where the callout word lives")
    XCTAssertTrue(texts.contains { $0.contains("The listener answers to:") && $0.contains("charlie") },
                  "the card names the addressed names (config + active agent)")
    let buttons = content.subviewsRecursive().compactMap { $0 as? NSButton }.map(\.title)
    XCTAssertTrue(buttons.contains("Hold to say the callout word"))
    XCTAssertTrue(buttons.contains("Save callout word"))
    let hold = try XCTUnwrap(
      content.subviewsRecursive().compactMap { $0 as? NSButton }
        .first { $0.title == "Hold to say the callout word" })
    XCTAssertTrue(hold.isEnabled, "the callout test unlocks when the ASR answers")
  }

  func testSavingTheCalloutWordWritesIdentityNameIntoTheConfig() throws {
    let (_, window, content, root) = makeCalloutWindow(config: #"{"preset":"local"}"#)
    defer { window.close() }
    let field = try XCTUnwrap(
      content.subviewsRecursive().compactMap { $0 as? NSTextField }
        .first { ($0 as? NSTextField)?.isEditable == true })
    field.stringValue = "charlie"
    let save = try XCTUnwrap(
      content.subviewsRecursive().compactMap { $0 as? NSButton }
        .first { $0.title == "Save callout word" })
    save.performClick(nil)
    XCTAssertEqual(CalloutWord.addressedNames(root: root), ["charlie"])
    let texts = content.subviewsRecursive().compactMap { $0 as? NSTextField }.map(\.stringValue)
    XCTAssertTrue(texts.contains { $0.contains("The listener answers to:") && $0.contains("charlie") })
  }
}

extension NSView {
  fileprivate func subviewsRecursive() -> [NSView] {
    subviews + subviews.flatMap { $0.subviewsRecursive() }
  }
}
