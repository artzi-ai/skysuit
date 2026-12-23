import AppKit
import Foundation
import XCTest
@testable import SkysuitApp

final class AgentViewTests: XCTestCase {
  private func tempRoot() -> URL {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(
      "skysuit-agentview-\(UUID().uuidString)", isDirectory: true)
    try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    return root
  }

  private func at(_ iso: String) -> Date { TranscriptFeed.instant(iso)! }

  private func point(_ iso: String, x: Double, y: Double, w: Double? = nil) -> AgentFocusPoint {
    AgentFocusPoint(at: iso, x: x, y: y, w: w, source: "focus", note: nil)
  }

  private func writePNG(_ url: URL, width: Int, height: Int) throws {
    let rep = NSBitmapImageRep(
      bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height,
      bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
      colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    let ctx = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = ctx
    NSColor.systemTeal.setFill()
    NSRect(x: 0, y: 0, width: width, height: height).fill()
    NSGraphicsContext.restoreGraphicsState()
    let data = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
    try data.write(to: url)
  }

  func testHeatHalvesEveryHalfLifeAndDropsTheOld() {
    let now = at("2026-12-15T22:05:00.000Z")
    let points = [
      point("2026-12-15T22:05:00.000Z", x: 0.2, y: 0.2),
      point("2026-12-15T22:04:35.000Z", x: 0.5, y: 0.5),
      point("2026-12-15T22:03:05.000Z", x: 0.7, y: 0.7),
      point("2026-12-15T22:01:00.000Z", x: 0.9, y: 0.9),
    ]
    let blobs = AgentHeat.blobs(points, now: now)
    XCTAssertEqual(blobs.count, 3)
    XCTAssertEqual(blobs[0].power, 1.0, accuracy: 0.001)
    XCTAssertEqual(blobs[1].power, 0.5, accuracy: 0.001)
    XCTAssertLessThan(blobs[2].power, 0.05)
    XCTAssertGreaterThan(blobs[2].power, 0.02)
    XCTAssertGreaterThan(blobs[0].radius, blobs[2].radius)
  }

  func testAWeightedPointIsHotterAndAClampedOneStaysInTheFrame() {
    let now = at("2026-12-15T22:05:00.000Z")
    let p = point("2026-12-15T22:05:00.000Z", x: 1.4, y: -0.2, w: 2)
    let blobs = AgentHeat.blobs([p], now: now)
    XCTAssertEqual(blobs.count, 1)
    XCTAssertEqual(blobs[0].power, 1.0, accuracy: 0.001)
    XCTAssertEqual(blobs[0].x, 1.0)
    XCTAssertEqual(blobs[0].y, 0.0)
  }

  func testAnEmptyFeedHasNoBlobs() {
    XCTAssertTrue(AgentHeat.blobs([], now: Date()).isEmpty)
  }

  func testTheFocusFeedRoundTripsAndKeepsItsRing() {
    let root = tempRoot()
    let dir = AgentStatusFile.dataDir(root: root)
    XCTAssertTrue(AgentFocusFeed.read(dir: dir).isEmpty)
    AgentFocusFeed.append(point("2026-12-15T22:01:00.000Z", x: 0.25, y: 0.5), dir: dir)
    AgentFocusFeed.append(point("2026-12-15T22:02:00.000Z", x: 0.75, y: 0.25), dir: dir)
    let points = AgentFocusFeed.read(dir: dir)
    XCTAssertEqual(points.count, 2)
    XCTAssertEqual(points[1].x, 0.75)
    let many = (0..<(AgentFocusFeed.limit + 5)).map { i in
      point("2026-12-15T22:02:00.000Z", x: Double(i) / Double(AgentFocusFeed.limit + 5), y: 0.5)
    }
    try? FileManager.default.removeItem(at: AgentFocusFeed.path(in: dir))
    for p in many { AgentFocusFeed.append(p, dir: dir) }
    let bounded = AgentFocusFeed.read(dir: dir)
    XCTAssertEqual(bounded.count, AgentFocusFeed.limit)
    XCTAssertEqual(bounded.last?.x, many.last?.x)
  }

  func testTheFocusSignatureChangesWhenTheFileIsWritten() {
    let root = tempRoot()
    let dir = AgentStatusFile.dataDir(root: root)
    let before = AgentFocusFeed.signature(dir: dir)
    AgentFocusFeed.append(point("2026-12-15T22:01:00.000Z", x: 0.5, y: 0.5), dir: dir)
    let after = AgentFocusFeed.signature(dir: dir)
    XCTAssertNotEqual(before, after)
    XCTAssertFalse(after.isEmpty)
  }

  func testTheLiveHeaderShowsLiveAndItsAge() {
    let now = at("2026-12-15T22:01:24.000Z")
    let shotAt = at("2026-12-15T22:01:12.000Z")
    XCTAssertEqual(
      AgentViewText.liveHeader(at: shotAt, now: now),
      "WHAT I SEE · live · 12 s ago")
    XCTAssertEqual(
      AgentViewText.liveHeader(at: nil, now: now),
      "WHAT I SEE · waiting for screen")
    XCTAssertEqual(AgentViewText.age(0.4), "just now")
    XCTAssertEqual(AgentViewText.age(12), "12 s ago")
    XCTAssertEqual(AgentViewText.age(125), "2 m ago")
    XCTAssertEqual(AgentViewText.age(nil), "—")
  }

  func testTheDefaultFrameSitsTopRightOfTheVisibleFrame() {
    let screen = NSScreen.main ?? NSScreen.screens[0]
    let vis = screen.visibleFrame
    let size = AgentViewLayout.defaultSize()
    let origin = AgentViewLayout.defaultOrigin(size: size, screen: screen)
    XCTAssertEqual(origin.x + size.width, vis.maxX - AgentViewLayout.margin)
    XCTAssertEqual(origin.y + size.height, vis.maxY - AgentViewLayout.margin)
    XCTAssertGreaterThanOrEqual(origin.x, vis.minX)
    XCTAssertGreaterThanOrEqual(origin.y, vis.minY)
    XCTAssertGreaterThan(size.width, AgentViewLayout.minSize.width)
  }

  func testThePictureAspectFitsInsideThePanelCentred() {
    let bounds = NSRect(x: 0, y: 0, width: 320, height: 280)
    let aspect: CGFloat = 1169.0 / 1800.0
    let rect = AgentViewLayout.imageRect(in: bounds, aspect: aspect)
    XCTAssertEqual(rect.width / rect.height, 1 / aspect, accuracy: 0.001)
    XCTAssertGreaterThanOrEqual(rect.minX, bounds.minX)
    XCTAssertLessThanOrEqual(rect.maxX, bounds.maxX)
    XCTAssertLessThanOrEqual(rect.maxY, bounds.maxY - AgentViewLayout.headerHeight)
    XCTAssertEqual(rect.midX, bounds.midX, accuracy: 0.001)
  }

  func testThePanelResizeKeepsThePicturesAspectRatio() {
    let aspect: CGFloat = 1169.0 / 1800.0
    let size = AgentViewLayout.sizedForAspect(width: 320, aspect: aspect)
    let atZero = NSRect(origin: .zero, size: size)
    let rect = AgentViewLayout.imageRect(in: atZero, aspect: aspect)
    XCTAssertEqual(rect.width, size.width - AgentViewLayout.padding * 2, accuracy: 0.5)
    XCTAssertEqual(
      rect.height, size.height - AgentViewLayout.headerHeight - AgentViewLayout.padding * 2,
      accuracy: 0.5)

    let dragged = AgentViewLayout.resizedSize(start: size, dx: 300, dy: 0, aspect: aspect)
    XCTAssertGreaterThan(dragged.width, size.width)
    XCTAssertEqual(
      dragged.height, AgentViewLayout.height(forWidth: dragged.width, aspect: aspect), accuracy: 0.001)
    let draggedRect = AgentViewLayout.imageRect(in: NSRect(origin: .zero, size: dragged), aspect: aspect)
    XCTAssertEqual(draggedRect.width / draggedRect.height, 1 / aspect, accuracy: 0.001)
    XCTAssertEqual(draggedRect.width, dragged.width - AgentViewLayout.padding * 2, accuracy: 0.5)

    let taller = AgentViewLayout.resizedSize(start: size, dx: 0, dy: 200, aspect: aspect)
    XCTAssertEqual(taller.height, size.height + 200, accuracy: 0.5)
    XCTAssertEqual(
      taller.width, AgentViewLayout.width(forHeight: taller.height, aspect: aspect), accuracy: 0.001)

    let tiny = AgentViewLayout.resizedSize(start: size, dx: -1000, dy: -1000, aspect: aspect)
    XCTAssertGreaterThanOrEqual(tiny.width, AgentViewLayout.minSize.width)
    XCTAssertGreaterThanOrEqual(tiny.height, AgentViewLayout.minSize.height)

    let vis = NSRect(x: 0, y: 0, width: 500, height: 400)
    let clamped = AgentViewLayout.clamp(
      NSRect(x: 450, y: 390, width: 1200, height: 800), aspect: aspect, to: vis)
    XCTAssertLessThanOrEqual(clamped.maxX, vis.maxX)
    XCTAssertLessThanOrEqual(clamped.maxY, vis.maxY)
    XCTAssertGreaterThanOrEqual(clamped.minX, vis.minX)
    XCTAssertGreaterThanOrEqual(clamped.minY, vis.minY)
    XCTAssertEqual(
      clamped.height, AgentViewLayout.height(forWidth: clamped.width, aspect: aspect), accuracy: 0.001)
  }

  func testANormalisedPointLandsTopLeftOriginOnThePicture() {
    let rect = NSRect(x: 10, y: 20, width: 200, height: 100)
    let tl = AgentViewLayout.viewPoint(x: 0, y: 0, in: rect)
    let br = AgentViewLayout.viewPoint(x: 1, y: 1, in: rect)
    let mid = AgentViewLayout.viewPoint(x: 0.5, y: 0.5, in: rect)
    XCTAssertEqual(tl.x, 10)
    XCTAssertEqual(tl.y, 120)
    XCTAssertEqual(br.x, 210)
    XCTAssertEqual(br.y, 20)
    XCTAssertEqual(mid.x, 110)
    XCTAssertEqual(mid.y, 70)
  }

  func testTheSavedFrameRoundTripsAndClampsOntoTheScreen() {
    let root = tempRoot()
    let dir = AgentStatusFile.dataDir(root: root)
    XCTAssertNil(AgentViewFrame.read(dir: dir))
    let frame = NSRect(x: 1400, y: 850, width: 360, height: 240)
    AgentViewFrame.write(frame, dir: dir)
    XCTAssertEqual(AgentViewFrame.read(dir: dir), frame)
    let tiny = NSRect(x: 10, y: 10, width: 40, height: 30)
    AgentViewFrame.write(tiny, dir: dir)
    XCTAssertNil(AgentViewFrame.read(dir: dir))

    let vis = NSRect(x: 0, y: 0, width: 1800, height: 1100)
    let clampedTiny = AgentViewLayout.clamp(NSRect(x: 200, y: 200, width: 20, height: 20), to: vis)
    XCTAssertEqual(clampedTiny.width, AgentViewLayout.minSize.width)
    XCTAssertEqual(clampedTiny.height, AgentViewLayout.minSize.height)
    let clampedOff = AgentViewLayout.clamp(NSRect(x: 5000, y: 5000, width: 320, height: 220), to: vis)
    XCTAssertLessThanOrEqual(clampedOff.maxX, vis.maxX)
    XCTAssertLessThanOrEqual(clampedOff.maxY, vis.maxY)
  }

  func testTheControllerTakesTheLiveScreenAndReadsTheFocusFeed() throws {
    let root = tempRoot()
    let dir = AgentStatusFile.dataDir(root: root)
    let freshISO = ISO8601DateFormatter().string(from: Date())
    AgentFocusFeed.append(point(freshISO, x: 0.5, y: 0.5), dir: dir)

    let controller = AgentViewController(root: root)
    var calls = 0
    var gotImage: CGImage?
    var gotAt: Date?
    controller.onChange = { image, at, _ in
      calls += 1
      gotImage = image
      gotAt = at
    }
    controller.reload()
    XCTAssertEqual(calls, 1)
    XCTAssertNil(gotImage, "no live frame yet — the observations shots do not fill it")
    XCTAssertEqual(controller.focus.count, 1)
    XCTAssertEqual(controller.blobs.count, 1)

    let obs = dir.appendingPathComponent("observations", isDirectory: true)
    try FileManager.default.createDirectory(at: obs, withIntermediateDirectories: true)
    try writePNG(obs.appendingPathComponent("shot-3000.png"), width: 80, height: 40)
    controller.reload()
    XCTAssertNil(controller.live)

    let tmp = root.appendingPathComponent("live.png")
    try writePNG(tmp, width: 60, height: 30)
    let img = try XCTUnwrap(CameraViewController.loadImage(tmp))
    let when = Date(timeIntervalSince1970: 100.0)
    let before = calls
    controller.acceptLiveScreen(img, at: when)
    XCTAssertEqual(calls, before + 1)
    XCTAssertEqual(controller.live?.width, 60)
    XCTAssertEqual(controller.liveAt, when)
    XCTAssertEqual(gotImage?.width, 60)
    XCTAssertEqual(gotAt, when)
  }

  func testTheCLILinesReportTheLiveScreenTheBlobsAndTheFrame() {
    let now = at("2026-12-15T22:05:12.000Z")
    let live = ScreenLiveStatus(at: "2026-12-15T22:05:00.000Z", width: 1800, height: 1169, error: nil)
    let lines = AgentViewText.lines(
      live: live,
      blobs: AgentHeat.blobs([point("2026-12-15T22:05:00.000Z", x: 0.5, y: 0.5)], now: now),
      frame: NSRect(x: 1400, y: 850, width: 360, height: 240), now: now
    )
    XCTAssertTrue(lines[0].contains("live screen 1800x1169"), lines[0])
    XCTAssertTrue(lines[0].contains("12 s ago"), lines[0])
    XCTAssertTrue(lines[0].contains("1 focus blob"), lines[0])
    XCTAssertTrue(lines[1].contains("360x240"), lines[1])
    let empty = AgentViewText.lines(live: nil, blobs: [], frame: nil, now: now)
    XCTAssertEqual(empty.first, "agentview: no live screen yet · 0 focus blob(s)")
    let denied = AgentViewText.lines(
      live: ScreenLiveStatus(
        at: "2026-12-15T22:05:00.000Z", width: 0, height: 0,
        error: "screen recording permission is not granted"),
      blobs: [], frame: nil, now: now)
    XCTAssertTrue(
      denied[0].contains("unavailable — screen recording permission is not granted"), denied[0])
  }

  func testTheLiveStatusRoundTripsAndTellsOkFromAnError() throws {
    let root = tempRoot()
    let dir = AgentStatusFile.dataDir(root: root)
    XCTAssertNil(ScreenLiveStatus.read(dir: dir))
    ScreenLiveStatus.write(dir: dir, width: 1800, height: 1169, at: Date())
    let ok = try XCTUnwrap(ScreenLiveStatus.read(dir: dir))
    XCTAssertTrue(ok.ok)
    XCTAssertEqual(ok.width, 1800)
    XCTAssertEqual(ok.height, 1169)
    XCTAssertNotNil(ok.instant)
    ScreenLiveStatus.writeError(dir: dir, error: "screen recording permission is not granted")
    let bad = try XCTUnwrap(ScreenLiveStatus.read(dir: dir))
    XCTAssertFalse(bad.ok)
    XCTAssertEqual(bad.error, "screen recording permission is not granted")
  }

  func testTheWebcamWindowReadsTheCameraFrameAndItsHeader() throws {
    let root = tempRoot()
    let dir = AgentStatusFile.dataDir(root: root)
    let cam = dir.appendingPathComponent("camera", isDirectory: true)
    try FileManager.default.createDirectory(at: cam, withIntermediateDirectories: true)
    let url = CameraViewController.frameURL(in: cam)
    try writePNG(url, width: 640, height: 360)

    let controller = CameraViewController(root: root)
    var got: CGImage?
    var gotAt: Date?
    controller.onChange = { img, when, _ in
      got = img
      gotAt = when
    }
    controller.reload()
    XCTAssertEqual(got?.width, 640)
    XCTAssertEqual(got?.height, 360)
    let frameAt = try XCTUnwrap(gotAt)
    let now = at("2026-12-15T22:05:12.000Z")
    XCTAssertEqual(
      CameraViewText.header(frameAt: frameAt, hasFrame: true, now: now).hasPrefix("WEBCAM · live · "),
      true)
    XCTAssertEqual(
      CameraViewText.header(frameAt: nil, hasFrame: false, now: now),
      "WEBCAM · no camera frame yet")
  }

  func testTheWebcamWindowHasItsOwnSavedFrameFile() {
    let root = tempRoot()
    let dir = AgentStatusFile.dataDir(root: root)
    let rect = NSRect(x: 900, y: 40, width: 320, height: 205)
    AgentViewFrame.write(rect, dir: dir, fileName: AgentViewFrame.cameraFileName)
    XCTAssertEqual(AgentViewFrame.read(dir: dir, fileName: AgentViewFrame.cameraFileName), rect)
    XCTAssertNil(AgentViewFrame.read(dir: dir), "the desktop panel's own frame file is untouched")
    XCTAssertEqual(AgentViewFrame.cameraFileName, "cameraview.json")
    let size = AgentViewLayout.sizedForAspect(width: 320, aspect: CameraViewLayout.defaultAspect)
    XCTAssertEqual(
      size.height, AgentViewLayout.height(forWidth: 320, aspect: 9.0 / 16.0), accuracy: 0.001)
    let screen = NSScreen.main ?? NSScreen.screens[0]
    let origin = AgentViewLayout.defaultCameraOrigin(size: size, screen: screen)
    XCTAssertEqual(origin.x + size.width, screen.visibleFrame.maxX - AgentViewLayout.margin)
    XCTAssertEqual(origin.y, screen.visibleFrame.minY + AgentViewLayout.margin)
  }

  func testTheCameraFocusReadingBecomesATopLeftHeatBlobAndBox() throws {
    let p = try JSONDecoder().decode(
      CameraPresence.self,
      from: Data(
        #"{"at":"2026-12-15T22:57:00.000Z","object":"face","size":0.3,"focus":0.8,"focusRaw":0.75,"bbox":{"x":0.25,"y":0.05,"w":0.5,"h":0.2}}"#
          .utf8))
    XCTAssertEqual(p.object, "face")
    XCTAssertEqual(p.focus, 0.8)
    let box = try XCTUnwrap(CameraHeat.boxRect(p))
    XCTAssertEqual(box.x, 0.25, accuracy: 1e-9)
    XCTAssertEqual(box.y, 0.75, accuracy: 1e-9, "Vision y-up 0.05..0.25 is near the BOTTOM: 1 − (y+h) top-left")
    XCTAssertEqual(box.w, 0.5, accuracy: 1e-9)
    XCTAssertEqual(box.h, 0.2, accuracy: 1e-9)
    let blob = try XCTUnwrap(CameraHeat.blob(for: p))
    XCTAssertEqual(blob.x, 0.5, accuracy: 1e-9)
    XCTAssertEqual(blob.y, 0.85, accuracy: 1e-9, "the blob centre follows the box centre (top-left space)")
    XCTAssertEqual(blob.radius, 0.5 * (0.25 + 0.04).squareRoot(), accuracy: 1e-9)
    XCTAssertEqual(blob.power, 0.20 + 0.80 * 0.8, accuracy: 1e-9)
    var far = p
    far = try JSONDecoder().decode(
      CameraPresence.self,
      from: Data(#"{"at":"2026-12-15T22:57:00.000Z","object":"face","focus":0,"bbox":{"x":0.25,"y":0.05,"w":0.5,"h":0.2}}"#.utf8))
    XCTAssertEqual(try XCTUnwrap(CameraHeat.blob(for: far)).power, 0.20, accuracy: 1e-9)
    XCTAssertNil(CameraHeat.blob(for: CameraPresence(at: nil, object: nil, size: 0, focus: 0, focusRaw: 0, bbox: nil)))
  }

  func testTheWebcamHeatBlobPaintsWarmPixelsAtTheObject() {
    let w = 310, h = 175
    var px = [UInt8](repeating: 0, count: w * h * 4)
    let ctx = CGContext(
      data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
      space: CGColorSpaceCreateDeviceRGB(),
      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.setFillColor(NSColor(white: 0.12, alpha: 1).cgColor)
    ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
    let p = CameraPresence(
      at: nil, object: "face", size: 0.2, focus: 1.0, focusRaw: 1.0,
      bbox: CameraPresence.Box(x: 0.4, y: 0.4, w: 0.2, h: 0.2))
    let blob = try! XCTUnwrap(CameraHeat.blob(for: p))
    CameraHeat.drawBlob(blob, in: CGRect(x: 0, y: 0, width: w, height: h), ctx: ctx)
    func pixel(_ x: Int, _ y: Int) -> (Int, Int, Int) {
      let i = (y * w + x) * 4
      return (Int(px[i]), Int(px[i + 1]), Int(px[i + 2]))
    }
    let c = pixel(w / 2, h / 2)
    XCTAssertGreaterThan(c.0, 120, "the blob centre must glow warm (got \(c))")
    XCTAssertGreaterThan(c.0 - c.2, 40)
    let corner = pixel(4, 4)
    XCTAssertLessThan(corner.0 - corner.2, 20, "away from the box the picture stays cool")
  }

  func testTheWebcamControllerCarriesTheCameraFocusReading() throws {
    let root = tempRoot()
    let cam = AgentStatusFile.dataDir(root: root).appendingPathComponent("camera", isDirectory: true)
    try FileManager.default.createDirectory(at: cam, withIntermediateDirectories: true)
    try writePNG(CameraViewController.frameURL(in: cam), width: 640, height: 360)
    let presence = CameraPresence(
      at: "2026-12-15T22:57:00.000Z", object: "face", size: 0.3, focus: 0.8, focusRaw: 0.75,
      bbox: CameraPresence.Box(x: 0.25, y: 0.05, w: 0.5, h: 0.2))
    try JSONEncoder().encode(presence).write(to: CameraPresence.path(in: cam))
    let controller = CameraViewController(root: root)
    var got: CameraPresence?
    controller.onChange = { _, _, p in got = p }
    controller.reload()
    XCTAssertEqual(got, presence)
  }

  func testTheWebcamControllerCarriesTheDepthMapAndReading() throws {
    let root = tempRoot()
    let cam = AgentStatusFile.dataDir(root: root).appendingPathComponent("camera", isDirectory: true)
    try FileManager.default.createDirectory(at: cam, withIntermediateDirectories: true)
    try writePNG(CameraViewController.frameURL(in: cam), width: 640, height: 360)
    try writePNG(CameraDepth.imagePath(in: cam), width: 518, height: 392)
    let reading = CameraDepth(
      at: "2026-12-16T00:00:00.000Z", width: 518, height: 392, min: 0.08, max: 1.0,
      mean: 0.36, center: 0.33, box: 0.48)
    try JSONEncoder().encode(reading).write(to: CameraDepth.path(in: cam))
    let controller = CameraViewController(root: root)
    var gotReading: CameraDepth?
    var gotDepth: CGImage?
    controller.onDepth = { img, _, r in
      gotDepth = img
      gotReading = r
    }
    controller.reload()
    XCTAssertEqual(gotDepth?.width, 518)
    XCTAssertEqual(gotDepth?.height, 392)
    XCTAssertEqual(gotReading, reading)
    XCTAssertEqual(controller.depthReading?.box ?? 0, 0.48, accuracy: 1e-9)
  }

  func testTheWebcamHeaderNamesTheDepthMapWhileItIsShown() {
    let frameAt = at("2026-12-16T00:00:00.000Z")
    let now = at("2026-12-16T00:00:03.000Z")
    XCTAssertEqual(
      CameraViewText.header(frameAt: frameAt, hasFrame: true, now: now, showsDepth: true),
      "WEBCAM · live · 3 s ago · depth map")
    XCTAssertEqual(
      CameraViewText.header(frameAt: frameAt, hasFrame: true, now: now, showsDepth: false),
      "WEBCAM · live · 3 s ago")
  }

  func testTheWebcamViewPaintsTheDepthMapOverThePicture() throws {
    let picture = solidPixelImage(width: 160, height: 90, r: 128, g: 128, b: 128)
    let depth = solidPixelImage(width: 160, height: 90, r: 230, g: 40, b: 50)
    let view = CameraViewView(frame: NSRect(x: 0, y: 0, width: 160, height: 90))
    view.look = SkinLook(skin: nil)
    view.picture = picture
    view.pictureAt = Date()
    view.depth = depth
    view.showsDepth = true
    view.muted = false
    let rect = AgentViewLayout.imageRect(in: view.bounds, aspect: CameraViewLayout.defaultAspect)
    let cx = Int(rect.midX), cyFromTop = Int(view.bounds.height - rect.midY)

    let withDepth = try XCTUnwrap(renderView(view))
    let warm = try XCTUnwrap(withDepth.colorAt(x: cx, y: cyFromTop))
    XCTAssertGreaterThan(
      warm.redComponent - warm.blueComponent, 0.3,
      "the depth map paints warm over the middle of the picture (got \(warm))")

    view.showsDepth = false
    let plain = try XCTUnwrap(renderView(view))
    let grey = try XCTUnwrap(plain.colorAt(x: cx, y: cyFromTop))
    XCTAssertEqual(grey.redComponent, grey.blueComponent, accuracy: 0.1, "depth off ⇒ the camera picture")
  }

  private func solidPixelImage(width: Int, height: Int, r: UInt8, g: UInt8, b: UInt8) -> CGImage {
    var bytes = [UInt8](repeating: 0, count: width * height * 4)
    for i in 0..<(width * height) {
      bytes[i * 4] = r
      bytes[i * 4 + 1] = g
      bytes[i * 4 + 2] = b
      bytes[i * 4 + 3] = 255
    }
    let provider = CGDataProvider(data: Data(bytes) as CFData)!
    return CGImage(
      width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
      space: CGColorSpaceCreateDeviceRGB(),
      bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
      provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
  }

  private func renderView(_ view: NSView) -> NSBitmapImageRep? {
    guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
    view.cacheDisplay(in: view.bounds, to: rep)
    return rep
  }

  func testTheCursorMapsThePointerOntoThePicture() {
    let screen = NSRect(x: 0, y: 0, width: 1800, height: 1169)
    let a = AgentCursorTracker.point(mouse: NSPoint(x: 100, y: 1119), screenFrame: screen)
    XCTAssertEqual(a?.x ?? -1, 100.0 / 1800.0, accuracy: 1e-9)
    XCTAssertEqual(a?.y ?? -1, 50.0 / 1169.0, accuracy: 1e-9, "Cocoa y 1119 is near the TOP → small top-left y")
    let mid = AgentCursorTracker.point(mouse: NSPoint(x: 900, y: 584.5), screenFrame: screen)
    XCTAssertEqual(mid?.x ?? -1, 0.5, accuracy: 1e-9)
    XCTAssertEqual(mid?.y ?? -1, 0.5, accuracy: 1e-9)
    XCTAssertNil(AgentCursorTracker.point(mouse: NSPoint(x: -5, y: 100), screenFrame: screen))
    XCTAssertNil(AgentCursorTracker.point(mouse: NSPoint(x: 2000, y: 100), screenFrame: screen))
  }

  func testTheCursorArrowIsDrawnWholeWithItsTipAtTheMappedPoint() {
    let w = 371, h = 241
    let rect = NSRect(x: 0, y: 0, width: w, height: h)
    let cursor = AgentCursor(x: 0.5, y: 0.4)
    let p = AgentViewLayout.viewPoint(x: cursor.x, y: cursor.y, in: rect)
    let k = max(0.7, min(1.6, rect.width / 260))
    var px = [UInt8](repeating: 0, count: w * h * 4)
    let ctx = CGContext(
      data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
      space: CGColorSpaceCreateDeviceRGB(),
      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.setFillColor(CGColor(red: 0.5, green: 0.5, blue: 0.5, alpha: 1))
    ctx.fill(rect)
    AgentCursorTracker.draw(cursor, in: rect, ctx: ctx)

    var minX = w, maxX = -1, minY = h, maxY = -1
    for my in 0..<h {
      for x in 0..<w {
        let i = (my * w + x) * 4
        if abs(Int(px[i]) - 128) > 20 {
          let vy = h - 1 - my
          minX = min(minX, x)
          maxX = max(maxX, x)
          minY = min(minY, vy)
          maxY = max(maxY, vy)
        }
      }
    }
    XCTAssertGreaterThanOrEqual(maxX, 0, "the cursor draws nothing")
    XCTAssertEqual(CGFloat(maxY), p.y, accuracy: 2.0, "the arrow's tip must sit at the mapped point")
    XCTAssertEqual(
      CGFloat(maxY - minY) + 1, 15.6 * k + 1.2, accuracy: 2.5,
      "the full arrow height (15.6·k + the 1.2 stroke), not only the tail hexagon (8.42·k)")
    XCTAssertEqual(CGFloat(maxX - minX) + 1, 9.8 * k + 1.2, accuracy: 2.5)
    let tipRow = h - 1 - Int((p.y - 2).rounded())
    let tipIdx = (tipRow * w + Int(p.x) + 1) * 4
    XCTAssertGreaterThan(abs(Int(px[tipIdx]) - 128), 20, "the tip just below the mapped point is painted")
  }

  private func twoRowImage() -> CGImage {
    let bytes: [UInt8] = [255, 0, 0, 255, 0, 0, 255, 255]
    let provider = CGDataProvider(data: Data(bytes) as CFData)!
    return CGImage(
      width: 1, height: 2, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: 4,
      space: CGColorSpaceCreateDeviceRGB(),
      bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
      provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
  }

  func testThePictureIsDrawnUprightNotVerticallyFlipped() {
    let shot = twoRowImage()
    let w = 1, h = 2
    var px = [UInt8](repeating: 0, count: w * h * 4)
    let ctx = CGContext(
      data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
      space: CGColorSpaceCreateDeviceRGB(),
      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    AgentViewView.drawShot(shot, in: NSRect(x: 0, y: 0, width: w, height: h), ctx: ctx)
    XCTAssertEqual(px[0], 255, "top row should be red (the image's own top row)")
    XCTAssertEqual(px[2], 0, "top row should be red, not blue")
    XCTAssertEqual(px[w * 4 + 2], 255, "bottom row should be blue")
  }
}
