import AppKit
import Foundation
import XCTest
@testable import SkysuitApp

final class CameraSpeakerTests: XCTestCase {
  private func entry(
    _ text: String, endedAt: String, speaker: String?, interim: Bool = false,
    sourceKind: String = "microphone", echo: Bool = false, event: String? = nil
  ) -> TranscriptEntry {
    TranscriptEntry(
      at: endedAt, sourceId: "mic", sourceKind: sourceKind,
      startedAt: endedAt, endedAt: endedAt,
      speaker: speaker, speakers: nil, text: text, mark: nil, interim: interim, echo: echo,
      event: event
    )
  }

  private func at(_ iso: String) -> Date { TranscriptFeed.instant(iso)! }

  private func box(_ x: Double, _ y: Double, _ w: Double, _ h: Double) -> CameraPresence.Box {
    CameraPresence.Box(x: x, y: y, w: w, h: h)
  }

  private func presence(_ people: [CameraPresence.Person]) -> CameraPresence {
    CameraPresence(
      at: "2026-12-17T10:15:49.000Z", object: "face", size: 0.25, focus: 0.5, focusRaw: 0.5,
      bbox: people.first?.bbox, people: people, who: people.first?.name)
  }

  private let presenceJSON = """
  {
    "at": "2026-12-17T10:17:32.654Z",
    "bbox": {"h": 0.33, "w": 0.186, "x": 0.518, "y": 0.325},
    "camera": "MacBook Pro Camera",
    "faces": 1,
    "focus": 0.497,
    "focusRaw": 0.492,
    "object": "face",
    "people": [
      {"bbox": {"h": 0.34, "w": 0.191, "x": 0.509, "y": 0.319}, "distance": 0.478, "name": "Ava", "size": 0.255},
      {"bbox": {"h": 0.2, "w": 0.12, "x": 0.1, "y": 0.4}, "name": null}
    ],
    "size": 0.247,
    "who": "Ava"
  }
  """

  func testDecodesTheCameraWatchPeopleAndWho() throws {
    let p = try JSONDecoder().decode(CameraPresence.self, from: Data(presenceJSON.utf8))
    XCTAssertEqual(p.who, "Ava")
    XCTAssertEqual(p.people?.count, 2)
    XCTAssertEqual(p.people?.first?.name, "Ava")
    XCTAssertEqual(p.people?.first?.bbox?.x, 0.509)
    XCTAssertNil(p.people?[1].name)
  }

  func testTheNamedInterimSpeakerIsTheOneTalking() {
    let now = at("2026-12-17T10:15:49.500Z")
    let entries = [
      entry("hello there", endedAt: "2026-12-17T10:15:40.000Z", speaker: "Ava"),
      entry("אני מדברת עברית", endedAt: "2026-12-17T10:15:49.400Z", speaker: "Tal", interim: true),
    ]
    XCTAssertEqual(CameraSpeaker.speaker(in: entries, now: now), "Tal")
  }

  func testOnlyANamedVoiceprintSpeakerCounts() {
    let now = at("2026-12-17T10:15:49.500Z")
    let end = "2026-12-17T10:15:49.400Z"
    XCTAssertNil(CameraSpeaker.speaker(in: [entry("x", endedAt: end, speaker: "not Ava", interim: true)], now: now))
    XCTAssertNil(CameraSpeaker.speaker(in: [entry("x", endedAt: end, speaker: "unknown", interim: true)], now: now))
    XCTAssertNil(CameraSpeaker.speaker(in: [entry("x", endedAt: end, speaker: nil, interim: true)], now: now))
    XCTAssertNil(CameraSpeaker.speaker(in: [entry("x", endedAt: end, speaker: "mic", interim: true)], now: now))
    XCTAssertNil(CameraSpeaker.speaker(in: [entry("echo", endedAt: end, speaker: "Ava", interim: true, echo: true)], now: now))
    XCTAssertNil(CameraSpeaker.speaker(in: [entry("*cough*", endedAt: end, speaker: "Ava", interim: true, event: "cough")], now: now))
    XCTAssertNil(CameraSpeaker.speaker(in: [entry("song", endedAt: end, speaker: "Ava", interim: true, sourceKind: "system")], now: now))
    let entries = [
      entry("x", endedAt: end, speaker: "not Ava", interim: true),
      entry("שלום", endedAt: end, speaker: "Ava", interim: true),
    ]
    XCTAssertEqual(CameraSpeaker.speaker(in: entries, now: now), "Ava")
  }

  func testTheSpeakerLingersBrieflyAfterTheUtteranceCloses() {
    let rows = [entry("שלום", endedAt: "2026-12-17T10:15:49.000Z", speaker: "Ava")]
    XCTAssertEqual(CameraSpeaker.speaker(in: rows, now: at("2026-12-17T10:15:49.800Z")), "Ava")
    XCTAssertNil(CameraSpeaker.speaker(in: rows, now: at("2026-12-17T10:15:56.000Z")))
  }

  func testAStaleInterimRowIsNotSpeech() {
    let rows = [entry("partial", endedAt: "2026-12-17T10:15:00.000Z", speaker: "Ava", interim: true)]
    XCTAssertNil(CameraSpeaker.speaker(in: rows, now: at("2026-12-17T10:15:49.000Z")))
  }

  func testMarkMatchesTheFaceTheCameraNamed() {
    let p = presence([
      CameraPresence.Person(name: "Ava", bbox: box(0.5, 0.3, 0.2, 0.3)),
      CameraPresence.Person(name: "Tal", bbox: box(0.1, 0.4, 0.12, 0.2)),
    ])
    let tal = CameraSpeaker.mark(speaker: "Tal", presence: p)
    XCTAssertEqual(tal?.speaker, "Tal")
    XCTAssertEqual(tal?.box.x, 0.1)
    let ava = CameraSpeaker.mark(speaker: "ava", presence: p)
    XCTAssertEqual(ava?.box.x, 0.5, "a name matches case-insensitively")
    XCTAssertNil(CameraSpeaker.mark(speaker: "not Ava", presence: p))
    XCTAssertNil(CameraSpeaker.mark(speaker: "Tal", presence: nil))
  }

  func testAnUnnamedFaceIsNeverBadgedWithANamedVoice() {
    let single = presence([CameraPresence.Person(name: nil, bbox: box(0.4, 0.3, 0.2, 0.3))])
    XCTAssertNil(CameraSpeaker.mark(speaker: "Tal", presence: single))
    XCTAssertNil(CameraSpeaker.mark(speaker: "Ava", presence: single))
    let two = presence([
      CameraPresence.Person(name: nil, bbox: box(0.4, 0.3, 0.2, 0.3)),
      CameraPresence.Person(name: "Ava", bbox: box(0.1, 0.4, 0.12, 0.2)),
    ])
    XCTAssertNil(CameraSpeaker.mark(speaker: "Tal", presence: two), "no guessing between two faces")
  }

  func testBadgeColorIsPerSpeaker() {
    let look = SkinLook(skin: nil)
    let wearer = CameraSpeaker.badgeColor(for: "Wearer", look: look)
    let tal = CameraSpeaker.badgeColor(for: "Tal", look: look)
    XCTAssertEqual(wearer, look.accent, "the wearer keeps the skin accent")
    XCTAssertNotEqual(tal, wearer, "Tal gets a different colour from the wearer")
    XCTAssertEqual(tal, CameraSpeaker.badgeColor(for: " tal ", look: look), "stable, trimmed, case-insensitive")
    XCTAssertNotEqual(tal, CameraSpeaker.badgeColor(for: "Yael", look: look), "another name, another colour")
  }

  func testBadgeSitsAboveTheHeadAndInsideThePicture() {
    let picture = NSRect(x: 0, y: 0, width: 360, height: 240)
    let face = box(0.4, 0.3, 0.2, 0.3)
    let r = CameraSpeaker.badgeRect(box: face, label: "Ava", in: picture)
    XCTAssertGreaterThanOrEqual(r.minY, 144 + 4 - 0.5, "above the head")
    XCTAssertEqual(r.midX, 180, accuracy: 1, "centred over the face")
    XCTAssertTrue(picture.contains(r))
    XCTAssertGreaterThan(r.width, r.height)

    let high = box(0.4, 0.78, 0.2, 0.2)
    let clamped = CameraSpeaker.badgeRect(box: high, label: "Tal", in: picture)
    XCTAssertTrue(picture.contains(clamped))
    XCTAssertLessThanOrEqual(clamped.maxY, picture.maxY - 2 + 0.01)
  }

  func testTheHeaderStillReadsPlainWithoutASpeaker() {
    XCTAssertNil(CameraSpeaker.speaker(in: [], now: Date()))
  }
}
