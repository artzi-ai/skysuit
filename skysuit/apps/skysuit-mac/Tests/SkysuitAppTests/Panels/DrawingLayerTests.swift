import XCTest
@testable import SkysuitApp

final class DrawingLayerTests: XCTestCase {
  private let at = "2026-12-15T11:55:00Z"
  private var atDate: Date { ISODate.parse(at)! }

  private func rectAnnotation(
    id: String = "r",
    interaction: AnnotationInteraction = .passThrough,
    lifetime: AnnotationLifetime? = nil,
    ttlMs: Double? = nil,
    anchor: AnnotationAnchor? = nil,
    rect: AnnotationRect = AnnotationRect(x: 0, y: 0, width: 20, height: 20)
  ) -> Annotation {
    Annotation(id: id, kind: .rect, interaction: interaction, createdAt: at, lifetime: lifetime, ttlMs: ttlMs, anchor: anchor, rect: rect)
  }

  func testLifetimeDefaultsToPersistentAndMomentaryExpiresAfterTtl() {
    let persistent = rectAnnotation()
    XCTAssertEqual(DrawingLayerModel.lifetime(of: persistent), .persistent)
    XCTAssertNil(DrawingLayerModel.expiresAt(persistent))
    XCTAssertFalse(DrawingLayerModel.isExpired(persistent, now: atDate.addingTimeInterval(10_000)))

    let momentary = rectAnnotation(lifetime: .momentary)
    XCTAssertEqual(DrawingLayerModel.expiresAt(momentary), atDate.addingTimeInterval(4))
    XCTAssertFalse(DrawingLayerModel.isExpired(momentary, now: atDate.addingTimeInterval(3.999)))
    XCTAssertTrue(DrawingLayerModel.isExpired(momentary, now: atDate.addingTimeInterval(4)))

    let short = rectAnnotation(lifetime: .momentary, ttlMs: 250)
    XCTAssertFalse(DrawingLayerModel.isExpired(short, now: atDate.addingTimeInterval(0.249)))
    XCTAssertTrue(DrawingLayerModel.isExpired(short, now: atDate.addingTimeInterval(0.25)))
  }

  func testPruneDropsFadedMomentaryAndKeepsPersistentAndTracking() {
    var model = DrawingLayerModel()
    let anchor = AnnotationAnchor(kind: "rect", rect: AnnotationRect(x: 0, y: 0, width: 5, height: 5))
    model.add(rectAnnotation(id: "p"))
    model.add(rectAnnotation(id: "t", lifetime: .tracking, anchor: anchor))
    model.add(rectAnnotation(id: "m", lifetime: .momentary))
    XCTAssertEqual(model.resolved(now: atDate.addingTimeInterval(4)).map(\.id), ["p", "t"])
    XCTAssertEqual(model.prune(now: atDate.addingTimeInterval(4)), 1)
    XCTAssertEqual(model.annotations.map(\.id), ["p", "t"])
  }

  func testTrackingFollowsItsAnchorRect() {
    let anchor = AnnotationAnchor(kind: "rect", rect: AnnotationRect(x: 100, y: 100, width: 40, height: 20))
    let moved = AnnotationRect(x: 200, y: 300, width: 40, height: 20)
    var model = DrawingLayerModel()
    model.add(rectAnnotation(id: "r", lifetime: .tracking, anchor: anchor, rect: AnnotationRect(x: 100, y: 100, width: 40, height: 20)))
    model.add(Annotation(id: "c", kind: .circle, interaction: .callback, createdAt: at, lifetime: .tracking, anchor: anchor, centre: AnnotationPoint(x: 120, y: 110), radius: 8))
    model.add(Annotation(id: "p", kind: .path, interaction: .passThrough, createdAt: at, lifetime: .tracking, anchor: anchor, points: [AnnotationPoint(x: 100, y: 100), AnnotationPoint(x: 140, y: 120)]))
    model.add(Annotation(id: "a", kind: .arrow, interaction: .ui, createdAt: at, lifetime: .tracking, anchor: anchor, from: AnnotationPoint(x: 100, y: 100), to: AnnotationPoint(x: 140, y: 120)))

    XCTAssertTrue(model.setAnchor(moved, for: "r"))
    XCTAssertTrue(model.setAnchor(moved, for: "c"))
    XCTAssertTrue(model.setAnchor(moved, for: "p"))
    XCTAssertTrue(model.setAnchor(moved, for: "a"))
    XCTAssertFalse(model.setAnchor(moved, for: "nope"))
    let live = model.resolved(now: atDate)
    XCTAssertEqual(live[0].rect, moved)
    XCTAssertEqual(live[1].centre, AnnotationPoint(x: 220, y: 310))
    XCTAssertEqual(live[2].points, [AnnotationPoint(x: 200, y: 300), AnnotationPoint(x: 240, y: 320)])
    XCTAssertEqual(live[3].from, AnnotationPoint(x: 200, y: 300))
    XCTAssertEqual(live[3].to, AnnotationPoint(x: 240, y: 320))

    let still = rectAnnotation(id: "s", anchor: anchor, rect: AnnotationRect(x: 100, y: 100, width: 40, height: 20))
    XCTAssertEqual(DrawingLayerModel.follow(still, anchorRect: moved), still)
  }

  func testHitTestMatchesEachKindAndTopmostWins() {
    let rect = rectAnnotation(id: "r", rect: AnnotationRect(x: 0, y: 0, width: 20, height: 20))
    let circle = Annotation(id: "c", kind: .circle, interaction: .callback, createdAt: at, centre: AnnotationPoint(x: 50, y: 50), radius: 10)
    let arrow = Annotation(id: "a", kind: .arrow, interaction: .ui, createdAt: at, from: AnnotationPoint(x: 0, y: 100), to: AnnotationPoint(x: 50, y: 100))
    let path = Annotation(id: "p", kind: .path, interaction: .passThrough, createdAt: at, points: [AnnotationPoint(x: 0, y: 0), AnnotationPoint(x: 10, y: 10), AnnotationPoint(x: 20, y: 0)])
    XCTAssertTrue(DrawingLayerModel.hitTest(rect, point: AnnotationPoint(x: 10, y: 10)))
    XCTAssertFalse(DrawingLayerModel.hitTest(rect, point: AnnotationPoint(x: 40, y: 40)))
    XCTAssertTrue(DrawingLayerModel.hitTest(circle, point: AnnotationPoint(x: 59, y: 50)))
    XCTAssertFalse(DrawingLayerModel.hitTest(circle, point: AnnotationPoint(x: 70, y: 50)))
    XCTAssertTrue(DrawingLayerModel.hitTest(arrow, point: AnnotationPoint(x: 25, y: 105)))
    XCTAssertFalse(DrawingLayerModel.hitTest(arrow, point: AnnotationPoint(x: 25, y: 130)))
    XCTAssertTrue(DrawingLayerModel.hitTest(path, point: AnnotationPoint(x: 5, y: 5)))
    XCTAssertFalse(DrawingLayerModel.hitTest(path, point: AnnotationPoint(x: 10, y: 40)))

    var model = DrawingLayerModel()
    let lower = rectAnnotation(id: "lo", rect: AnnotationRect(x: 0, y: 0, width: 100, height: 100))
    let upper = rectAnnotation(id: "hi", interaction: .callback, rect: AnnotationRect(x: 20, y: 20, width: 30, height: 30))
    model.add(lower)
    model.add(upper)
    XCTAssertEqual(model.topmost(at: AnnotationPoint(x: 30, y: 30), now: atDate)?.id, "hi")
    XCTAssertEqual(model.topmost(at: AnnotationPoint(x: 90, y: 90), now: atDate)?.id, "lo")
    XCTAssertNil(model.topmost(at: AnnotationPoint(x: 200, y: 200), now: atDate))
  }

  func testFeedFileReadsTheContractShapeAndMissingIsNil() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("skysuit-drawing-test-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }

    XCTAssertNil(try DrawingFeedFile.read(dir: dir))

    let json = """
    {
      "at": "2026-12-15T11:55:00.000Z",
      "annotations": [
        {"id": "r1", "kind": "rect", "interaction": "callback", "createdAt": "2026-12-15T11:55:00Z",
         "lifetime": "tracking", "anchor": {"kind": "ax", "role": "AXButton", "title": "Send", "rect": {"x": 10, "y": 20, "width": 100, "height": 40}},
         "rect": {"x": 10, "y": 20, "width": 100, "height": 40}, "style": {"label": "the Send button"}},
        {"id": "f1", "kind": "path", "interaction": "pass-through", "createdAt": "2026-12-15T11:55:00Z",
         "lifetime": "momentary", "ttlMs": 2000, "points": [{"x": 1, "y": 2}, {"x": 3, "y": 4}]}
      ],
      "anchors": {"r1": {"x": 50, "y": 60, "width": 100, "height": 40}}
    }
    """
    try json.write(to: DrawingFeedFile.path(in: dir), atomically: true, encoding: .utf8)

    let feed = try XCTUnwrap(try DrawingFeedFile.read(dir: dir))
    XCTAssertEqual(feed.annotations.count, 2)
    XCTAssertEqual(feed.annotations[0].interaction, .callback)
    XCTAssertEqual(feed.annotations[0].lifetime, .tracking)
    XCTAssertEqual(feed.annotations[0].anchor?.role, "AXButton")
    XCTAssertEqual(feed.annotations[1].points?.count, 2)
    XCTAssertEqual(feed.anchors["r1"], AnnotationRect(x: 50, y: 60, width: 100, height: 40))

    var model = DrawingLayerModel()
    model.replace(with: feed)
    let live = model.resolved(now: atDate)
    XCTAssertEqual(live[0].rect, AnnotationRect(x: 50, y: 60, width: 100, height: 40))
    XCTAssertEqual(live[1].kind, .path)
    XCTAssertEqual(DrawingFeedFile.line(live[0]), "[tracking] rect r1 — callback — the Send button")
  }

  func testFreehandIsAMomentaryPathAnnotation() {
    let points = [AnnotationPoint(x: 1, y: 2), AnnotationPoint(x: 3, y: 4), AnnotationPoint(x: 5, y: 6)]
    let now = atDate
    let freehand = Annotation(
      id: "freehand-1",
      kind: .path,
      interaction: .passThrough,
      createdAt: ISODate.string(now),
      lifetime: .momentary,
      ttlMs: DrawingLayerModel.defaultTtlMs,
      points: points
    )
    var model = DrawingLayerModel()
    model.add(freehand)
    XCTAssertEqual(model.resolved(now: now.addingTimeInterval(1)).first?.points, points)
    XCTAssertTrue(model.resolved(now: now.addingTimeInterval(5)).isEmpty)
    XCTAssertTrue(DrawingLayerModel.hitTest(freehand, point: AnnotationPoint(x: 4, y: 5)))
  }

  func testControllerPicksUpAFeedWrittenByItsOwnProcess() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("skysuit-drawing-own-\(UUID().uuidString)")
    let dir = root.appendingPathComponent("data/drawings", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }

    let controller = DrawingLayerController(root: root)
    var seen: [[Annotation]] = []
    controller.onChange = { seen.append($0) }
    controller.startWatching()
    defer { controller.stopWatching() }
    XCTAssertTrue(controller.annotations.isEmpty)

    let json = """
    {"at": "2026-12-15T11:55:00.000Z", "annotations": [{"id": "own-1", "kind": "circle", "interaction": "pass-through", "createdAt": "2026-12-15T11:55:00.000Z", "lifetime": "persistent", "centre": {"x": 10, "y": 10}, "radius": 5}], "anchors": {}}
    """
    try json.write(to: DrawingFeedFile.path(in: dir), atomically: true, encoding: .utf8)
    let deadline = Date().addingTimeInterval(1.5)
    while Date() < deadline && controller.annotations.isEmpty {
      RunLoop.main.run(until: Date().addingTimeInterval(0.05))
    }
    XCTAssertEqual(controller.annotations.map(\.id), ["own-1"])
    XCTAssertEqual(seen.last?.map(\.id), ["own-1"])
  }

  func testImageAnnotationDecodesHitsAndFollows() throws {
    let json = """
    {"id":"img-1","kind":"image","interaction":"pass-through","createdAt":"2026-12-19T10:38:00Z","src":"/tmp/draft.png","rect":{"x":100,"y":50,"width":400,"height":200}}
    """
    let a = try JSONDecoder().decode(Annotation.self, from: Data(json.utf8))
    XCTAssertEqual(a.kind, .image)
    XCTAssertEqual(a.src, "/tmp/draft.png")
    XCTAssertEqual(a.rect, AnnotationRect(x: 100, y: 50, width: 400, height: 200))
    XCTAssertTrue(DrawingLayerModel.hitTest(a, point: AnnotationPoint(x: 300, y: 150)))
    XCTAssertFalse(DrawingLayerModel.hitTest(a, point: AnnotationPoint(x: 600, y: 150)))

    var tracking = a
    tracking.lifetime = .tracking
    tracking.anchor = AnnotationAnchor(kind: "rect", rect: AnnotationRect(x: 100, y: 50, width: 400, height: 200))
    let moved = DrawingLayerModel.follow(tracking, anchorRect: AnnotationRect(x: 10, y: 20, width: 300, height: 100))
    XCTAssertEqual(moved.rect, AnnotationRect(x: 10, y: 20, width: 300, height: 100))
  }

  func testARewrittenImageFileRepublishesTheLayer() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("skysuit-drawing-img-\(UUID().uuidString)")
    let dir = root.appendingPathComponent("data/drawings", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let png = root.appendingPathComponent("draft.png")
    try Data([0x89, 0x50, 0x4e, 0x47]).write(to: png)

    let feed = """
    {"at": "2026-12-19T10:40:00Z", "annotations": [{"id": "img-1", "kind": "image", "interaction": "pass-through", "createdAt": "2026-12-19T10:40:00Z", "src": "\(png.path)", "rect": {"x": 0, "y": 0, "width": 100, "height": 50}}], "anchors": {}}
    """
    try feed.write(to: DrawingFeedFile.path(in: dir), atomically: true, encoding: .utf8)

    let controller = DrawingLayerController(root: root)
    var changes = 0
    controller.onChange = { _ in changes += 1 }
    controller.startWatching()
    defer { controller.stopWatching() }
    let deadline = Date().addingTimeInterval(1.5)
    while Date() < deadline && changes == 0 { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
    XCTAssertEqual(changes, 1)
    XCTAssertEqual(controller.annotations.first?.kind, .image)

    try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(10)], ofItemAtPath: png.path)
    let deadline2 = Date().addingTimeInterval(1.5)
    while Date() < deadline2 && changes < 2 { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
    XCTAssertEqual(changes, 2)
  }

  func testPanelIsClickThroughUntilInteractive() {
    let controller = DrawingLayerPanelController()
    XCTAssertFalse(controller.interactive)
    XCTAssertTrue(controller.panel.ignoresMouseEvents)
    XCTAssertGreaterThan(controller.panel.level.rawValue, NSWindow.Level.mainMenu.rawValue)
    controller.setInteractive(true)
    XCTAssertTrue(controller.interactive)
    XCTAssertFalse(controller.panel.ignoresMouseEvents)
    controller.setInteractive(false)
    XCTAssertTrue(controller.panel.ignoresMouseEvents)
  }

  func testInteractiveExitsOnEscapeOrPanelExit() {
    let controller = DrawingLayerPanelController()
    var changes: [Bool] = []
    controller.onInteractiveChange = { changes.append($0) }
    controller.setInteractive(true)
    XCTAssertTrue(controller.interactive)
    XCTAssertTrue(controller.panel.acceptsKey)
    controller.view.onExitInteractive?()
    XCTAssertFalse(controller.interactive)
    XCTAssertTrue(controller.panel.ignoresMouseEvents)
    XCTAssertFalse(controller.panel.acceptsKey)
    controller.exitInteractive()
    XCTAssertEqual(changes, [true, false])
  }
}
