import XCTest
@testable import SkysuitApp

/// the callout-word test — the names the listener addresses
/// (config identity.name + active roster agent name) and whether a transcript would be
/// marked will-act, mirroring packages/audio/src/address.ts nameAddresser.
final class CalloutWordTests: XCTestCase {
  func testVerdictIsAPlainNameHitWhenTheCalloutWordStartsThePhrase() {
    let v = CalloutWord.verdict(heard: "charlie can you see the screen", names: ["charlie"])
    XCTAssertTrue(v.addressed)
    XCTAssertEqual(v.reason, "heard \"charlie\"")
  }

  func testVerdictIsNotAddressedWhenTheNameIsMissing() {
    let v = CalloutWord.verdict(heard: "can you see the screen", names: ["charlie", "Skysuit"])
    XCTAssertFalse(v.addressed)
    XCTAssertNil(v.reason)
  }

  func testVerdictSurvivesAnAsrSplitCompoundName() {
    let v = CalloutWord.verdict(heard: "sky suit, draw a box", names: ["Skysuit"])
    XCTAssertTrue(v.addressed)
    XCTAssertEqual(v.reason, "heard \"Skysuit\" (ASR-split)")
  }

  func testVerdictIsCaseInsensitiveAndSquishMirrorsTheListenersFallback() {
    XCTAssertTrue(CalloutWord.verdict(heard: "Charlie: hello", names: ["charlie"]).addressed)
    // the listener's squished fallback matches any transcript that CONTAINS the name
    // (listen-cli address.ts does the same) — this mirrors it, it is not a stricter rule
    let v = CalloutWord.verdict(heard: "charlies everywhere", names: ["charlie"])
    XCTAssertTrue(v.addressed)
    XCTAssertEqual(v.reason, "heard \"charlie\" (ASR-split)")
  }

  func testAddressNamesIncludeConfigAndTheActiveRosterAgentOnly() throws {
    let root = FileManager.default.temporaryDirectory
      .appendingPathComponent("skysuit-callout-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let configDir = root.appendingPathComponent("config", isDirectory: true)
    try FileManager.default.createDirectory(at: configDir, withIntermediateDirectories: true)
    try #"{"preset":"local","identity":{"name":"Skysuit"}}"#.write(
      to: configDir.appendingPathComponent("skysuit.config.json"), atomically: true, encoding: .utf8)
    XCTAssertEqual(CalloutWord.addressedNames(root: root), ["Skysuit"])

    let dataDir = root.appendingPathComponent("data", isDirectory: true)
    try FileManager.default.createDirectory(at: dataDir, withIntermediateDirectories: true)
    let rec = { (id: String, name: String) in
      #"{"id":"\#(id)","name":"\#(name)","provider":"local","model":"m","skin":"default","createdAt":"2026-12-25T00:00:00Z"}"#
    }
    let roster = #"{"active":"a1","agents":[\#(rec("a1", "charlie")),\#(rec("a2", "muse"))]}"#
    try roster.write(
      to: dataDir.appendingPathComponent("agents.json"), atomically: true, encoding: .utf8)
    XCTAssertEqual(CalloutWord.addressedNames(root: root), ["Skysuit", "charlie"],
                   "the active agent's name joins the config name; an inactive one is not addressed")
  }

  func testWriteNameSetsIdentityNameAndKeepsTheRestOfTheConfig() throws {
    let root = FileManager.default.temporaryDirectory
      .appendingPathComponent("skysuit-callout-write-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let configDir = root.appendingPathComponent("config", isDirectory: true)
    try FileManager.default.createDirectory(at: configDir, withIntermediateDirectories: true)
    let url = configDir.appendingPathComponent("skysuit.config.json")
    try #"{"preset":"local","audio":{"asr":{"engine":"whisper-cli"}}}"#.write(
      to: url, atomically: true, encoding: .utf8)

    XCTAssertTrue(CalloutWord.writeName("  charlie ", root: root))
    let obj = try XCTUnwrap(
      JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
    XCTAssertEqual((obj["identity"] as? [String: Any])?["name"] as? String, "charlie")
    XCTAssertEqual(obj["preset"] as? String, "local", "the rest of the config is kept")
    XCTAssertNotNil((obj["audio"] as? [String: Any])?["asr"], "the audio block is kept")
    XCTAssertEqual(CalloutWord.addressedNames(root: root), ["charlie"])
  }
}
