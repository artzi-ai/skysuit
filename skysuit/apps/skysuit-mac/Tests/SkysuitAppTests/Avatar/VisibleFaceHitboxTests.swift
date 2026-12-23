import XCTest
import AppKit
@testable import SkysuitApp

final class VisibleFaceHitboxTests: XCTestCase {
  private let repoRoot = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .deletingLastPathComponent()

  private func notchDropSlot(notch: CGFloat = 220) throws -> (SkinManifest, SkinLook, CGRect) {
    let skin = try Skins.readSkin(dir: repoRoot.appendingPathComponent("skins/notch-drop"))
    let look = SkinLook(skin: skin)
    let span = CGFloat(try XCTUnwrap(skin.slot?.span))
    let awake = try XCTUnwrap(SkinGlyph.faceImage(try XCTUnwrap(skin.face?.image)))
    let slotW = (notch * span).rounded()
    let slotH = (slotW * CGFloat(awake.height) / CGFloat(awake.width)).rounded()
    return (skin, look, CGRect(x: 400, y: 500, width: slotW, height: slotH))
  }

  func testTheCollapsedHitboxIsTheCompactTabNotTheExpandedSlot() throws {
    let (skin, look, slot) = try notchDropSlot()
    let collapsed = try XCTUnwrap(VisibleFaceHitbox.faceRect(in: slot, look: look, state: "idle"))
    let awake = try XCTUnwrap(VisibleFaceHitbox.faceRect(in: slot, look: look, state: "listening"))
    let notchW = slot.width / CGFloat(try XCTUnwrap(skin.slot?.span))
    let idleSpan = CGFloat(try XCTUnwrap(skin.face?.idleSpan))
    let resting = try XCTUnwrap(SkinGlyph.faceImage(try XCTUnwrap(skin.face?.idle)))
    let expectedH = notchW * idleSpan * CGFloat(resting.height) / CGFloat(resting.width)

    XCTAssertEqual(collapsed.width, notchW * idleSpan, accuracy: 1)
    XCTAssertEqual(collapsed.height, expectedH, accuracy: 1)
    XCTAssertEqual(collapsed.maxY, slot.maxY, accuracy: 0.5)
    XCTAssertEqual(collapsed.midX, slot.midX, accuracy: 0.5)
    XCTAssertLessThan(collapsed.height, slot.height * 0.5, "the collapsed hitbox is the tab, not the expanded pod")

    XCTAssertEqual(awake.width, slot.width, accuracy: 1)
    XCTAssertEqual(awake.height, slot.height, accuracy: 1)
    XCTAssertEqual(awake.maxY, slot.maxY, accuracy: 0.5)
    XCTAssertGreaterThan(awake.height, collapsed.height * 2)
  }

  func testTheGrowingDropBetweenRestingAndAwake() throws {
    let (_, look, slot) = try notchDropSlot()
    let awake = try XCTUnwrap(VisibleFaceHitbox.faceRect(in: slot, look: look, state: "listening"))
    let mid = try XCTUnwrap(VisibleFaceHitbox.faceRect(in: slot, look: look, state: "listening", morph: 0.5))
    XCTAssertEqual(mid.height, awake.height * 0.5, accuracy: 2, "the drop grows down from the notch")
    XCTAssertEqual(mid.maxY, slot.maxY, accuracy: 0.5)
  }

  func testOnlyARestingAwakeFacePairIsHandled() throws {
    let hal = try Skins.readSkin(dir: repoRoot.appendingPathComponent("skins/hal-9000"))
    let halLook = SkinLook(skin: hal)
    XCTAssertNil(VisibleFaceHitbox.faceRect(in: CGRect(x: 0, y: 0, width: 88, height: 88), look: halLook, state: "idle"))
    XCTAssertNil(VisibleFaceHitbox.contains(.zero, in: CGRect(x: 0, y: 0, width: 88, height: 88), look: halLook, state: "idle"))

    let wings = try Skins.readSkin(dir: repoRoot.appendingPathComponent("skins/notch-wings"))
    let wingsLook = SkinLook(skin: wings)
    XCTAssertNil(VisibleFaceHitbox.faceRect(in: CGRect(x: 0, y: 0, width: 1184, height: 128), look: wingsLook, state: "idle"))
  }

  func testTheCollapsedFaceDoesNotAnswerInTheExpandedPodArea() throws {
    let (_, look, slot) = try notchDropSlot()
    let podMiddle = CGPoint(x: slot.midX, y: slot.maxY - slot.height * 0.5)
    XCTAssertEqual(VisibleFaceHitbox.contains(podMiddle, in: slot, look: look, state: "listening"), true)
    XCTAssertEqual(VisibleFaceHitbox.contains(podMiddle, in: slot, look: look, state: "idle"), false,
                   "a collapsed notch must not answer in the expanded area")

    let tab = CGPoint(x: slot.midX, y: slot.maxY - 8)
    XCTAssertEqual(VisibleFaceHitbox.contains(tab, in: slot, look: look, state: "idle"), true)

    let corner = CGPoint(x: slot.minX + 2, y: slot.maxY - slot.height + 2)
    XCTAssertEqual(VisibleFaceHitbox.contains(corner, in: slot, look: look, state: "listening"), false)
  }

  func testAvatarHoverHonoursTheVisibleFaceHitbox() {
    let slot = CGRect(x: 600, y: 700, width: 220, height: 268)
    let pod = NSPoint(x: slot.midX, y: slot.midY)
    XCTAssertFalse(AvatarHover.contains(point: pod, lensFrame: slot, faceHit: false))
    XCTAssertTrue(AvatarHover.contains(point: pod, lensFrame: slot, faceHit: true))
    let agent = NSRect(x: slot.maxX + 30, y: slot.maxY - 20, width: 37, height: 37)
    XCTAssertTrue(
      AvatarHover.contains(point: NSPoint(x: agent.midX, y: agent.midY), lensFrame: slot, agentFrame: agent, faceHit: false))
  }

  func testTheCompactOnlyVariantNeverExpandsButStillBecomesActive() throws {
    let skin = try Skins.readSkin(dir: repoRoot.appendingPathComponent("skins/notch-drop-compact"))
    let look = SkinLook(skin: skin)
    XCTAssertEqual(look.faceExpands, false)
    let span = CGFloat(try XCTUnwrap(skin.slot?.span))
    let awake = try XCTUnwrap(SkinGlyph.faceImage(try XCTUnwrap(skin.face?.image)))
    let slotW = (220 * span).rounded()
    let slotH = (slotW * CGFloat(awake.height) / CGFloat(awake.width)).rounded()
    let slot = CGRect(x: 400, y: 500, width: slotW, height: slotH)

    let idle = try XCTUnwrap(VisibleFaceHitbox.faceRect(in: slot, look: look, state: "idle"))
    let listening = try XCTUnwrap(VisibleFaceHitbox.faceRect(in: slot, look: look, state: "listening"))
    XCTAssertEqual(idle, listening, "the compact-only face is the tab in every state")
    XCTAssertLessThan(listening.height, slot.height * 0.5, "it never grows to the expanded pod")

    let podMiddle = CGPoint(x: slot.midX, y: slot.maxY - slot.height * 0.5)
    XCTAssertEqual(VisibleFaceHitbox.contains(podMiddle, in: slot, look: look, state: "listening"), false)
    let tab = CGPoint(x: slot.midX, y: slot.maxY - 8)
    XCTAssertEqual(VisibleFaceHitbox.contains(tab, in: slot, look: look, state: "listening"), true)

    let pad = MuteBubblePanel.lensPadding
    let view = MuteBubbleView(
      frame: NSRect(origin: .zero, size: NSSize(width: slot.width + 2 * pad, height: slot.height + 2 * pad)))
    view.look = look
    view.isMuted = false
    _ = view.stepFaceMorph(now: Date(timeIntervalSince1970: 100))
    _ = view.stepFaceMorph(now: Date(timeIntervalSince1970: 100.2))
    XCTAssertEqual(view.morphNow, 0, accuracy: 0.001, "compact-only never morphs to the awake pod")
  }

  func testTheWorkingBoxAnchorsToTheVisibleFaceNotTheTallSlot() throws {
    let compactSkin = try Skins.readSkin(dir: repoRoot.appendingPathComponent("skins/notch-drop-compact"))
    let compactLook = SkinLook(skin: compactSkin)
    let awake = try XCTUnwrap(SkinGlyph.faceImage(try XCTUnwrap(compactSkin.face?.image)))
    let span = CGFloat(try XCTUnwrap(compactSkin.slot?.span))
    let slotW = (220 * span).rounded()
    let slotH = (slotW * CGFloat(awake.height) / CGFloat(awake.width)).rounded()
    let slot = CGRect(x: 400, y: 1000 - slotH, width: slotW, height: slotH)

    for state in ["idle", "listening", "thinking", "acting"] {
      let face = try XCTUnwrap(VisibleFaceHitbox.faceRect(in: slot, look: compactLook, state: state))
      XCTAssertEqual(face.maxY, slot.maxY, accuracy: 0.5, "the tab stays at the notch (\(state))")
      XCTAssertLessThan(face.height, slot.height * 0.5, "the face is the compact tab, not the pod slot (\(state))")
      let text = "changing files"
      let size = WorkingChipLayout.size(for: text)
      let origin = WorkingChipLayout.origin(text: text, lensFrame: face)
      XCTAssertEqual(origin.y + size.height + WorkingChipLayout.gapBelowAvatar, face.minY, accuracy: 0.5)
      XCTAssertEqual(origin.x + size.width / 2, face.midX, accuracy: 0.5)
      XCTAssertGreaterThan(origin.y, slot.minY + slot.height * 0.5, "the box sits under the tab, not at the pod's end (\(state))")
    }

    let dropSkin = try Skins.readSkin(dir: repoRoot.appendingPathComponent("skins/notch-drop"))
    let dropLook = SkinLook(skin: dropSkin)
    let idle = try XCTUnwrap(VisibleFaceHitbox.faceRect(in: slot, look: dropLook, state: "idle"))
    let awakeFace = try XCTUnwrap(VisibleFaceHitbox.faceRect(in: slot, look: dropLook, state: "listening"))
    XCTAssertLessThan(idle.height, awakeFace.height * 0.5, "collapsed = the tab")
    XCTAssertEqual(awakeFace.height, slot.height, accuracy: 1, "awake = the pod")

    let hal = try Skins.readSkin(dir: repoRoot.appendingPathComponent("skins/hal-9000"))
    XCTAssertNil(
      VisibleFaceHitbox.faceRect(in: CGRect(x: 856, y: 1029, width: 88, height: 88), look: SkinLook(skin: hal), state: "idle"))
  }

  func testStoppedRestsAsTheCompactTabOnTheExpandableNotchDrop() throws {
    let (_, look, slot) = try notchDropSlot()
    let idle = try XCTUnwrap(VisibleFaceHitbox.faceRect(in: slot, look: look, state: "idle"))
    let stopped = try XCTUnwrap(VisibleFaceHitbox.faceRect(in: slot, look: look, state: "stopped"))
    XCTAssertEqual(stopped, idle, "stopped rests as the compact tab, not the pod")

    let pad = MuteBubblePanel.lensPadding
    let view = MuteBubbleView(
      frame: NSRect(origin: .zero, size: NSSize(width: slot.width + 2 * pad, height: slot.height + 2 * pad)))
    view.look = look
    view.agentState = "stopped"
    view.isMuted = false
    _ = view.stepFaceMorph(now: Date(timeIntervalSince1970: 100))
    _ = view.stepFaceMorph(now: Date(timeIntervalSince1970: 100.2))
    XCTAssertEqual(view.faceState, "stopped")
    XCTAssertEqual(view.morphNow, 0, accuracy: 0.001, "stopped rests as the tab even unmuted")
  }

  func testTheAvatarClickTargetFollowsTheVisibleFace() throws {
    let (_, look, slot) = try notchDropSlot()
    let pad = MuteBubblePanel.lensPadding
    let size = NSSize(width: slot.width + 2 * pad, height: slot.height + 2 * pad)
    let view = MuteBubbleView(frame: NSRect(origin: .zero, size: size))
    view.look = look
    let slotInView = CGRect(x: pad, y: pad, width: slot.width, height: slot.height)
    let pod = NSPoint(x: slotInView.midX, y: slotInView.maxY - slotInView.height * 0.5)
    let tab = NSPoint(x: slotInView.midX, y: slotInView.maxY - 8)

    view.isMuted = true
    XCTAssertEqual(view.hitTest(tab), view, "the compact tab is the click target")
    XCTAssertNil(view.hitTest(pod), "a collapsed suit has no click target in the expanded pod's area")

    view.isMuted = false
    XCTAssertEqual(view.hitTest(pod), view, "the awake pod is the click target")
  }

  func testThePanelAcceptsClicksOnlyOnTheDrawnFace() throws {
    let compact = try Skins.readSkin(dir: repoRoot.appendingPathComponent("skins/notch-drop-compact"))
    let root = FileManager.default.temporaryDirectory
      .appendingPathComponent("skysuit-clickthrough-\(UUID().uuidString)", isDirectory: true)
    try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let panel = MuteBubblePanel(root: root)
    defer { panel.hide() }
    panel.apply(look: SkinLook(skin: compact))
    panel.setMuted(true)
    let slot = panel.lensFrame
    XCTAssertTrue(panel.acceptsClick(at: NSPoint(x: slot.midX, y: slot.maxY - 8)))
    XCTAssertFalse(panel.acceptsClick(at: NSPoint(x: slot.midX, y: slot.maxY - slot.height * 0.5)))
    XCTAssertFalse(panel.acceptsClick(at: NSPoint(x: panel.frame.minX + 2, y: panel.frame.midY)))
    XCTAssertFalse(panel.clickThrough)
    panel.setClickThrough(true)
    XCTAssertTrue(panel.clickThrough)
    panel.setClickThrough(false)
    XCTAssertFalse(panel.clickThrough)
  }
}
