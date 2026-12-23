import AppKit
import XCTest
@testable import SkysuitApp

final class FeedbackTests: XCTestCase {
  func testTheTwoDoorsHaveTheirOwnWords() {
    XCTAssertEqual(FeedbackKind.feedback.menuTitle, "Send feedback…")
    XCTAssertEqual(FeedbackKind.bug.menuTitle, "Report a bug…")
    XCTAssertEqual(FeedbackKind.feedback.windowTitle, "Send feedback")
    XCTAssertEqual(FeedbackKind.bug.windowTitle, "Report a bug")
    XCTAssertEqual(FeedbackKind.feedback.subject, "Skysuit feedback")
    XCTAssertEqual(FeedbackKind.bug.subject, "Skysuit bug report")
    XCTAssertNotEqual(FeedbackKind.feedback.lead, FeedbackKind.bug.lead)
    // no mail client is named any more — Send goes straight to the app's own endpoint
    XCTAssertFalse(FeedbackKind.feedback.lead.lowercased().contains("email app"))
    XCTAssertFalse(FeedbackKind.bug.lead.lowercased().contains("email app"))
  }

  func testEndpointIsOurArtziDomain() {
    XCTAssertEqual(FeedbackClient.endpoint.absoluteString, "https://skysuit.artzi.ai/api/feedback")
    XCTAssertFalse(FeedbackClient.endpoint.absoluteString.contains("workspace"))
  }

  func testDiagnosticsNameBuildOsArchMachineAndAgent() {
    let agent = FeedbackDiagnostics.Agent(name: "Muse", provider: "openrouter", model: "anthropic/claude-sonnet")
    let diag = FeedbackDiagnostics.current(
      version: "0.2.2", build: "247", os: "Version 15.2", arch: "arm64", machine: "MacBookPro18,3", agent: agent)
    XCTAssertEqual(diag.line, "Skysuit 0.2.2 (build 247) · macOS Version 15.2 · arm64 · MacBookPro18,3")
    XCTAssertEqual(diag.agentLine, "Agent Muse · openrouter · anthropic/claude-sonnet")
    XCTAssertEqual(
      diag.text,
      "Skysuit 0.2.2 (build 247) · macOS Version 15.2 · arm64 · MacBookPro18,3\nAgent Muse · openrouter · anthropic/claude-sonnet")
    // no agent active: the machine line stands alone
    let bare = FeedbackDiagnostics.current(version: "1", build: "2", os: "o", arch: "arm64", machine: "Mac14,2")
    XCTAssertNil(bare.agentLine)
    XCTAssertEqual(bare.text, "Skysuit 1 (build 2) · macOS o · arm64 · Mac14,2")
    // the live machine is a real identifier, never empty
    XCTAssertFalse(FeedbackDiagnostics.currentMachine.isEmpty)
  }

  func testEmailValidation() {
    XCTAssertTrue(FeedbackClient.isValidEmail("user@example.com"))
    XCTAssertTrue(FeedbackClient.isValidEmail("  someone+tag@example.co.il  "))
    XCTAssertFalse(FeedbackClient.isValidEmail(""))
    XCTAssertFalse(FeedbackClient.isValidEmail("   "))
    XCTAssertFalse(FeedbackClient.isValidEmail("not-an-address"))
    XCTAssertFalse(FeedbackClient.isValidEmail("a@b"))
    XCTAssertFalse(FeedbackClient.isValidEmail("a b@example.com"))
  }

  func testSendGateNamesTheMissingHalf() {
    // the dialog said nothing while Send sat grey — the gate is now named
    XCTAssertEqual(
      FeedbackWindowController.sendGate(email: "", message: ""),
      "Enter your email address — Send needs one.")
    XCTAssertEqual(
      FeedbackWindowController.sendGate(email: "testing from my-mac", message: "testing"),
      "That isn't an email address — Send needs one like you@example.com.")
    XCTAssertEqual(
      FeedbackWindowController.sendGate(email: "user@example.com", message: "   "),
      "Type your message — Send needs something to send.")
    XCTAssertNil(FeedbackWindowController.sendGate(email: "user@example.com", message: "it broke"))
  }

  func testPayloadNeedsBothAnEmailAndAMessage() {
    let diag = FeedbackDiagnostics.current(version: "1", build: "2", os: "o", arch: "arm64", machine: "Mac14,2")
    XCTAssertNil(FeedbackClient.payload(kind: .feedback, email: "", message: "hi", diagnostics: diag))
    XCTAssertNil(FeedbackClient.payload(kind: .feedback, email: "no", message: "hi", diagnostics: diag))
    XCTAssertNil(FeedbackClient.payload(kind: .bug, email: "user@example.com", message: "  \n\t ", diagnostics: diag))
    XCTAssertNotNil(FeedbackClient.payload(kind: .bug, email: "user@example.com", message: "it broke", diagnostics: diag))
  }

  func testPayloadCarriesTheReportAndTheFacts() throws {
    let agent = FeedbackDiagnostics.Agent(name: "Muse", provider: "openrouter", model: "anthropic/claude-sonnet")
    let diag = FeedbackDiagnostics.current(
      version: "0.2.2", build: "247", os: "Version 15.2", arch: "arm64", machine: "MacBookPro18,3", agent: agent)
    let payload = try XCTUnwrap(
      FeedbackClient.payload(kind: .bug, email: "  user@example.com ", message: "  it crashed  ", diagnostics: diag))
    XCTAssertEqual(payload.v, 1)
    XCTAssertEqual(payload.kind, "bug")
    XCTAssertEqual(payload.email, "user@example.com")
    XCTAssertEqual(payload.message, "it crashed")
    XCTAssertEqual(payload.subject, "Skysuit bug report")
    XCTAssertEqual(payload.page, "skysuit-mac")
    XCTAssertEqual(
      payload.app,
      FeedbackPayload.App(version: "0.2.2", build: "247", os: "Version 15.2", arch: "arm64", machine: "MacBookPro18,3"))
    XCTAssertEqual(
      payload.agent, FeedbackPayload.Agent(name: "Muse", provider: "openrouter", model: "anthropic/claude-sonnet"))

    let json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(payload)) as? [String: Any]
    XCTAssertEqual(json?["kind"] as? String, "bug")
    XCTAssertEqual(json?["email"] as? String, "user@example.com")
    XCTAssertEqual(json?["message"] as? String, "it crashed")
    XCTAssertEqual((json?["app"] as? [String: Any])?["machine"] as? String, "MacBookPro18,3")
    XCTAssertEqual((json?["agent"] as? [String: Any])?["name"] as? String, "Muse")
  }

  func testPayloadWithoutAnActiveAgentOmitsIt() throws {
    let diag = FeedbackDiagnostics.current(version: "1", build: "2", os: "o", arch: "arm64", machine: "Mac14,2")
    let payload = try XCTUnwrap(
      FeedbackClient.payload(kind: .feedback, email: "user@example.com", message: "nice", diagnostics: diag))
    XCTAssertNil(payload.agent)
    XCTAssertEqual(payload.kind, "feedback")
    XCTAssertEqual(payload.subject, "Skysuit feedback")
  }

  // MARK: — images 

  private func fakeImage(_ name: String, _ kind: FeedbackImage.Kind) -> FeedbackImage {
    FeedbackImage(
      name: name, mime: "image/jpeg", kind: kind.rawValue, bytes: 3,
      data: Data("abc".utf8).base64EncodedString())
  }

  func testImageSetCapsAtThreeIncludingTheScreenshot() {
    XCTAssertEqual(FeedbackImageRules.maxCount, 3)
    var set = FeedbackAttachmentSet()
    // opt-in: nothing attached until the user ticks the screenshot or attaches a file
    XCTAssertFalse(set.screenshotOn)
    XCTAssertEqual(set.count, 0)
    XCTAssertEqual(set.room, 3)
    XCTAssertEqual(set.countLine, FeedbackImageRules.countLine(count: 0))

    XCTAssertTrue(set.add(fakeImage("a.png", .attached)))
    XCTAssertTrue(set.add(fakeImage("b.png", .attached)))
    XCTAssertTrue(set.add(fakeImage("screenshot.jpg", .screenshot)))
    // the generated screenshot leads, and counts against the three
    XCTAssertTrue(set.images[0].isScreenshot)
    XCTAssertTrue(set.screenshotOn)
    XCTAssertEqual(set.count, 3)
    XCTAssertFalse(set.canAdd)
    XCTAssertEqual(set.room, 0)
    XCTAssertFalse(set.add(fakeImage("c.png", .attached)))
    XCTAssertEqual(set.count, 3)
    XCTAssertEqual(set.countLine, FeedbackImageRules.countLine(count: 3))

    // unticking the screenshot frees exactly one slot
    set.removeScreenshot()
    XCTAssertFalse(set.screenshotOn)
    XCTAssertTrue(set.canAdd)
    XCTAssertEqual(set.count, 2)
    XCTAssertTrue(set.add(fakeImage("c.png", .attached)))
    XCTAssertFalse(set.add(fakeImage("d.png", .attached)))

    set.remove(at: 0)
    XCTAssertEqual(set.count, 2)
    set.remove(at: 99) // out of range is a no-op
    XCTAssertEqual(set.count, 2)
    set.reset()
    XCTAssertEqual(set.count, 0)
    XCTAssertFalse(set.screenshotOn)
  }

  func testPayloadCarriesAtMostThreeImages() throws {
    let diag = FeedbackDiagnostics.current(version: "1", build: "2", os: "o", arch: "arm64", machine: "Mac14,2")
    // no images: the key is absent from the JSON, not an empty array
    let plain = try XCTUnwrap(
      FeedbackClient.payload(kind: .feedback, email: "user@example.com", message: "hi", diagnostics: diag))
    XCTAssertNil(plain.images)
    let plainJSON = try JSONSerialization.jsonObject(with: JSONEncoder().encode(plain)) as? [String: Any]
    XCTAssertNil(plainJSON?["images"])

    let five = (0..<5).map { fakeImage("i\($0).jpg", $0 == 0 ? .screenshot : .attached) }
    let payload = try XCTUnwrap(
      FeedbackClient.payload(
        kind: .bug, email: "user@example.com", message: "it broke", diagnostics: diag, images: five))
    XCTAssertEqual(payload.images?.count, 3)
    XCTAssertEqual(payload.images?.first?.kind, "screenshot")
    let obj = try JSONSerialization.jsonObject(with: JSONEncoder().encode(payload)) as? [String: Any]
    let arr = try XCTUnwrap(obj?["images"] as? [[String: Any]])
    XCTAssertEqual(arr.count, 3)
    XCTAssertEqual(arr[0]["name"] as? String, "i0.jpg")
    XCTAssertEqual(arr[0]["mime"] as? String, "image/jpeg")
    XCTAssertEqual(arr[0]["kind"] as? String, "screenshot")
  }

  func testRetakeReplacesTheScreenshotInPlace() {
    // Retake swaps the screenshot for a fresh capture — same lead slot,
    // attachments untouched, never a fourth image.
    var set = FeedbackAttachmentSet()
    XCTAssertTrue(set.add(fakeImage("a.png", .attached)))
    XCTAssertTrue(set.add(fakeImage("shot1.jpg", .screenshot)))
    XCTAssertTrue(set.add(fakeImage("b.png", .attached)))
    XCTAssertEqual(set.count, 3)
    let fresh = fakeImage("shot2.jpg", .screenshot)
    XCTAssertTrue(set.replaceScreenshot(with: fresh))
    XCTAssertEqual(set.count, 3)
    XCTAssertEqual(set.images.map(\.name), ["shot2.jpg", "a.png", "b.png"])
    XCTAssertTrue(set.screenshotOn)
    // an attachment cannot pose as the screenshot
    XCTAssertFalse(set.replaceScreenshot(with: fakeImage("c.png", .attached)))
    XCTAssertEqual(set.images.map(\.name), ["shot2.jpg", "a.png", "b.png"])
    // with the screenshot removed, a retake re-adds it at the front when there is room
    var none = FeedbackAttachmentSet()
    XCTAssertTrue(none.add(fakeImage("a.png", .attached)))
    XCTAssertTrue(none.replaceScreenshot(with: fresh))
    XCTAssertEqual(none.images.map(\.name), ["shot2.jpg", "a.png"])
    XCTAssertTrue(none.screenshotOn)
    // and a full set with no screenshot can never fit a retake
    var full = FeedbackAttachmentSet()
    XCTAssertTrue(full.add(fakeImage("a.png", .attached)))
    XCTAssertTrue(full.add(fakeImage("b.png", .attached)))
    XCTAssertTrue(full.add(fakeImage("c.png", .attached)))
    XCTAssertFalse(full.replaceScreenshot(with: fresh))
    XCTAssertEqual(full.count, 3)
  }

  func testImagePrepareDownscalesAnAttachmentToJPEG() throws {
    let w = 2000, h = 1200
    let rep = try XCTUnwrap(
      NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8, samplesPerPixel: 4,
        hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSColor.systemBlue.setFill()
    NSRect(x: 0, y: 0, width: w, height: h).fill()
    NSGraphicsContext.restoreGraphicsState()
    let png = try XCTUnwrap(rep.representation(using: .png, properties: [:]))

    let image = try XCTUnwrap(
      FeedbackImagePrepare.image(from: png, name: "Screen Shot 2026-12-24 at 09.00.00.png"))
    XCTAssertEqual(image.mime, "image/jpeg")
    XCTAssertEqual(image.kind, "attached")
    XCTAssertEqual(image.name, "Screen Shot 2026-12-24 at 09.00.00.png")
    let jpeg = try XCTUnwrap(Data(base64Encoded: image.data))
    XCTAssertEqual(jpeg.count, image.bytes)
    XCTAssertLessThanOrEqual(jpeg.count, FeedbackImageRules.maxBytesEach)
    let decoded = try XCTUnwrap(NSImage(data: jpeg))
    let out = try XCTUnwrap(decoded.representations.first)
    XCTAssertLessThanOrEqual(max(out.pixelsWide, out.pixelsHigh), FeedbackImageRules.maxDimension)

    // garbage in, nothing out
    XCTAssertNil(FeedbackImagePrepare.image(from: Data("not an image".utf8), name: "x.png"))
    XCTAssertNil(FeedbackImagePrepare.image(from: Data(), name: "x.png"))
  }

  // MARK: — the agent's feedback tool + the sent list 

  func testFeedbackStoreRecordsNewestFirstPrefillsEmailAndClears() {
    let dir = URL(fileURLWithPath: "/tmp/sw-fbstore-\(UUID().uuidString.prefix(8))", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    XCTAssertEqual(FeedbackStore.load(dataDir: dir), [])
    FeedbackStore.record(id: "f-1", kind: .feedback, email: "a@example.com", message: "first one", dataDir: dir)
    let after = FeedbackStore.record(
      id: "f-2", kind: .bug, email: "b@example.com", message: "  it broke\nagain ", dataDir: dir)
    XCTAssertEqual(after.map(\.id), ["f-2", "f-1"])
    XCTAssertEqual(after.first?.kind, "bug")
    XCTAssertEqual(after.first?.email, "b@example.com")
    XCTAssertEqual(after.first?.subject, "Skysuit bug report")
    XCTAssertEqual(FeedbackStore.lastEmail(dataDir: dir), "b@example.com")
    XCTAssertEqual(FeedbackStore.excerpt("  it broke\nagain "), "it broke again")
    XCTAssertEqual(FeedbackStore.load(dataDir: dir).count, 2)
    FeedbackStore.clear(dataDir: dir)
    XCTAssertEqual(FeedbackStore.load(dataDir: dir), [])
  }

  // MARK: — dragging images onto the dialog 

  private func makePNG(width: Int = 40, height: Int = 30) throws -> Data {
    let rep = try XCTUnwrap(
      NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8, samplesPerPixel: 4,
        hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSColor.systemGreen.setFill()
    NSRect(x: 0, y: 0, width: width, height: height).fill()
    NSGraphicsContext.restoreGraphicsState()
    return try XCTUnwrap(rep.representation(using: .png, properties: [:]))
  }

  private func scratchPasteboard() -> NSPasteboard {
    let pb = NSPasteboard(name: NSPasteboard.Name("skysuit-feedback-drop-test-\(UUID().uuidString)"))
    pb.clearContents()
    return pb
  }

  func testDroppingImageFilesAttachesImagesAndSkipsNonImages() throws {
    let dir = URL(fileURLWithPath: "/tmp/sw-fbdrop-\(UUID().uuidString.prefix(8))", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let png = try makePNG()
    let img = dir.appendingPathComponent("my-shot.png")
    let txt = dir.appendingPathComponent("notes.txt")
    try png.write(to: img)
    try Data("hello".utf8).write(to: txt)

    // only a non-image file: not a drop we take
    let textOnly = scratchPasteboard()
    XCTAssertTrue(textOnly.writeObjects([txt as NSURL]))
    XCTAssertFalse(FeedbackImageDrop.carriesImages(textOnly))
    let refused = FeedbackImageDrop.images(from: textOnly)
    XCTAssertEqual(refused.images.count, 0)
    XCTAssertEqual(refused.skipped, 1)

    // an image file + a text file: the image lands, the text is counted as skipped
    let mixed = scratchPasteboard()
    XCTAssertTrue(mixed.writeObjects([img as NSURL, txt as NSURL]))
    XCTAssertTrue(FeedbackImageDrop.carriesImages(mixed))
    let dropped = FeedbackImageDrop.images(from: mixed)
    XCTAssertEqual(dropped.images.count, 1)
    XCTAssertEqual(dropped.skipped, 1)
    let one = try XCTUnwrap(dropped.images.first)
    XCTAssertEqual(one.name, "my-shot.png")
    XCTAssertEqual(one.kind, "attached")
    XCTAssertEqual(one.mime, "image/jpeg")
    XCTAssertGreaterThan(one.bytes, 0)
    // and it joins the same capped set as Attach Image…
    var set = FeedbackAttachmentSet()
    XCTAssertTrue(set.add(one))
    XCTAssertEqual(set.count, 1)

    // an empty drag carries nothing
    let empty = scratchPasteboard()
    XCTAssertFalse(FeedbackImageDrop.carriesImages(empty))
    XCTAssertEqual(FeedbackImageDrop.images(from: empty).images.count, 0)
    XCTAssertEqual(FeedbackImageDrop.images(from: empty).skipped, 0)
  }

  func testDroppingRawImageDataFromAnotherApp() throws {
    let png = try makePNG()
    let pb = scratchPasteboard()
    XCTAssertTrue(pb.setData(png, forType: .png))
    XCTAssertTrue(FeedbackImageDrop.carriesImages(pb))
    let dropped = FeedbackImageDrop.images(from: pb)
    XCTAssertEqual(dropped.images.count, 1)
    XCTAssertEqual(dropped.skipped, 0)
    let img = try XCTUnwrap(dropped.images.first)
    XCTAssertEqual(img.kind, "attached")
    XCTAssertEqual(img.mime, "image/jpeg")
    XCTAssertEqual(img.name, "dragged-image.jpg")
    XCTAssertLessThanOrEqual(img.bytes, FeedbackImageRules.maxBytesEach)

    // garbage raw data is refused, not attached
    let junk = scratchPasteboard()
    XCTAssertTrue(junk.setData(Data("not an image".utf8), forType: .png))
    let refused = FeedbackImageDrop.images(from: junk)
    XCTAssertEqual(refused.images.count, 0)
    XCTAssertEqual(refused.skipped, 1)
  }
}
