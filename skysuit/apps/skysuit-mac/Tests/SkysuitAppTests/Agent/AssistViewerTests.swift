import CoreGraphics
import Foundation
import XCTest
@testable import SkysuitApp

/// THE ASSISTER'S SIDE: the ASSISTED SCREEN panel's pure
/// state — frame decode, status text, the one-time screen-view ask, link errors — and the
/// JPEG frame the assisted app pushes (its base64 must open with the relay's `/9j/`).
final class AssistViewerTests: XCTestCase {
  private func poll(
    status: String = "linked",
    machine: String? = "my-mac",
    sessionCategories: [String] = [],
    actions: [AssistAction] = []
  ) -> AssistPoll {
    AssistPoll(
      role: "assister",
      request: AssistRequestView(
        id: "6058e63408", machine: machine, install: "inst", status: status,
        sessionCategories: sessionCategories, createdAt: "2026-12-25T12:00:00.000Z",
        expiresAt: "2026-12-25T12:15:00.000Z", linkedAt: "2026-12-25T12:01:00.000Z", endedAt: nil),
      actions: actions)
  }

  private func action(id: String = "a1", category: String = "screen-view", status: String = "pending")
    -> AssistAction
  {
    AssistAction(
      id: id, requestId: "6058e63408", category: category, ask: nil, status: status,
      decision: nil, result: nil, createdAt: "2026-12-25T12:01:00.000Z", answeredAt: nil,
      completedAt: nil)
  }

  // MARK: - relay shapes

  func testDecodesLinkAndFramePayloads() throws {
    let linked = try JSONDecoder().decode(
      AssistLinked.self,
      from: Data(#"{"ok":true,"id":"6058e63408","role":"assister","key":"k-a","status":"linked"}"#.utf8))
    XCTAssertEqual(linked.key, "k-a")
    XCTAssertEqual(linked.status, "linked")

    let framePoll = try JSONDecoder().decode(
      AssistFramePoll.self,
      from: Data(
        #"{"ok":true,"role":"assister","status":"linked","frame":{"jpegB64":"/9j/AAAA","at":"2026-12-25T12:02:00.000Z","w":960,"h":600}}"#
          .utf8))
    XCTAssertEqual(framePoll.frame?.jpegB64, "/9j/AAAA")
    XCTAssertEqual(framePoll.frame?.w, 960)
    XCTAssertEqual(framePoll.frame?.at, "2026-12-25T12:02:00.000Z")
  }

  // MARK: - the viewer state machine

  func testLinkThenScreenAskThenFrameThenEnd() {
    let model = AssistViewerModel()
    XCTAssertFalse(model.isActive)
    XCTAssertFalse(model.needsScreenAsk, "nothing to ask while idle")

    model.linked(id: "6058e63408")
    XCTAssertTrue(model.isActive)
    XCTAssertTrue(model.needsScreenAsk, "a fresh linked session asks screen-view once")

    // a poll before the ask: still no action → still needs the ask
    model.apply(poll(actions: []))
    XCTAssertEqual(model.machine, "my-mac")
    XCTAssertTrue(model.needsScreenAsk)

    model.markAsked()
    XCTAssertFalse(model.needsScreenAsk, "asked → never re-ask this session")

    // the card is pending on the assisted machine
    model.apply(poll(actions: [action(status: "pending")]))
    XCTAssertTrue(model.screenCardPending)
    model.apply(poll(actions: [action(status: "allowed")]))
    XCTAssertFalse(model.screenCardPending)

    model.applyFrame(
      AssistFrame(jpegB64: "/9j/AAAA", at: "2026-12-25T12:02:00.000Z", w: 960, h: 600))
    XCTAssertEqual(model.frame?.w, 960)
    XCTAssertEqual(model.frameAt, ISODate.parse("2026-12-25T12:02:00.000Z"))

    // ended on the relay (either side) ends the panel
    model.apply(poll(status: "ended"))
    XCTAssertEqual(model.phase, .ended)
    XCTAssertFalse(model.isActive)
  }

  func testAScreenActionAlreadyOnTheRelayIsNeverAskedAgain() {
    let model = AssistViewerModel()
    model.linked(id: "6058e63408")
    model.apply(poll(actions: [action(category: "screen-view", status: "allowed")]))
    XCTAssertFalse(model.needsScreenAsk)
    model.apply(poll(actions: [action(category: "shell", status: "allowed")]))
    XCTAssertTrue(model.needsScreenAsk, "a non-screen action does not count")
  }

  func testASecondLinkStartsAFreshSession() {
    let model = AssistViewerModel()
    model.linked(id: "6058e63408", machine: "first-mac")
    model.apply(poll(actions: [action(category: "screen-view", status: "allowed")]))
    model.markAsked()
    model.applyFrame(
      AssistFrame(jpegB64: "/9j/AAAA", at: "2026-12-25T12:02:00.000Z", w: 960, h: 600))
    model.end()

    // a SECOND link in the same app instance (R150 → R156): nothing of the first
    // session may survive — the ask, the actions, the categories, the stale frame
    model.linked(id: "9f1c2b3a4d")
    XCTAssertTrue(model.isActive)
    XCTAssertEqual(model.requestId, "9f1c2b3a4d")
    XCTAssertFalse(model.askedScreen, "the first session's markAsked() must not stick")
    XCTAssertTrue(model.needsScreenAsk, "the second link asks screen-view again")
    XCTAssertTrue(model.actions.isEmpty)
    XCTAssertTrue(model.sessionCategories.isEmpty)
    XCTAssertNil(model.frame)
    XCTAssertNil(model.frameAt)
    XCTAssertNil(model.machine, "the first session's machine name does not ride a new link")

    // and the new session's ask behaves like a first one
    model.markAsked()
    XCTAssertFalse(model.needsScreenAsk)
  }

  // MARK: - text

  func testMachineLineAndStatus() {
    XCTAssertEqual(AssistViewerText.machineLine(machine: "my-mac", id: "6058e63408"), "my-mac · assist 6058e63408")
    XCTAssertEqual(AssistViewerText.machineLine(machine: nil, id: "6058e63408"), "remote Mac · assist 6058e63408")
    XCTAssertEqual(AssistViewerText.machineLine(machine: "  ", id: nil), "remote Mac")
    XCTAssertEqual(AssistViewerText.status(phase: .idle, frameAge: nil, asking: false), "not connected")
    XCTAssertEqual(AssistViewerText.status(phase: .ended, frameAge: 3, asking: false), "ended")
    XCTAssertEqual(
      AssistViewerText.status(phase: .linked(id: "x"), frameAge: nil, asking: true), "asking to see the screen…")
    XCTAssertEqual(
      AssistViewerText.status(phase: .linked(id: "x"), frameAge: nil, asking: false), "waiting for screen…")
    XCTAssertEqual(AssistViewerText.status(phase: .linked(id: "x"), frameAge: 2, asking: false), "live · 2 s ago")
  }

  func testLinkErrorsArePlainEnglish() {
    XCTAssertTrue(AssistViewerText.linkError("bad_code", status: 403).contains("Wrong code"))
    XCTAssertTrue(AssistViewerText.linkError("expired", status: 410).contains("expired"))
    XCTAssertTrue(AssistViewerText.linkError("not_open", status: 409).contains("already linked"))
    XCTAssertTrue(AssistViewerText.linkError("not_found", status: 404).contains("No assist request"))
    XCTAssertTrue(AssistViewerText.linkError("weird", status: 502).contains("weird"))
    XCTAssertTrue(AssistViewerText.linkError("", status: 502).contains("http_502"))
  }

  func testScreenCategories() {
    XCTAssertTrue(AssistText.isScreenCategory("screen-view"))
    XCTAssertTrue(AssistText.isScreenCategory("SCREEN-MAC"))
    XCTAssertTrue(AssistText.isScreenCategory(" screen "))
    XCTAssertFalse(AssistText.isScreenCategory("shell"))
    XCTAssertEqual(AssistText.categoryLabel("screen-view"), "see your screen")
  }

  // MARK: - the pushed frame honours the relay contract

  func testEncodeMakesAJPEGWhoseBase64OpensWithTheRelayMagic() throws {
    let width = 8, height = 6
    let space = CGColorSpaceCreateDeviceRGB()
    let ctx = try XCTUnwrap(
      CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
        space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    ctx.setFillColor(CGColor(red: 0.2, green: 0.5, blue: 0.9, alpha: 1))
    ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
    let image = try XCTUnwrap(ctx.makeImage())

    let shot = try XCTUnwrap(AssistScreenCapture.encode(image, quality: 0.5))
    XCTAssertEqual(shot.w, width)
    XCTAssertEqual(shot.h, height)
    let data = try XCTUnwrap(Data(base64Encoded: shot.jpegBase64))
    XCTAssertEqual(Array(data.prefix(3)), [0xFF, 0xD8, 0xFF], "a JPEG starts FF D8 FF")
    XCTAssertTrue(shot.jpegBase64.hasPrefix("/9j/"), "the relay refuses anything else")
  }
}
