import XCTest
import AppKit
@testable import SkysuitApp

private let repoRoot = URL(fileURLWithPath: #filePath)
  .deletingLastPathComponent()
  .deletingLastPathComponent()
  .deletingLastPathComponent()
  .deletingLastPathComponent()
  .deletingLastPathComponent()
  .deletingLastPathComponent()
  .deletingLastPathComponent()

private func allSkins() -> [String: SkinManifest] {
  var pool: [String: SkinManifest] = [:]
  for (id, skin) in Skins.loadDir(repoRoot.appendingPathComponent("skysuit/packages/skins/examples")) { pool[id] = skin }
  for (id, skin) in Skins.loadDir(repoRoot.appendingPathComponent("skins")) { pool[id] = skin }
  return pool
}

private struct Pixel { let r: Int; let g: Int; let b: Int; let a: Int }

private func pixel(_ rep: NSBitmapImageRep, _ x: Int, _ y: Int) -> Pixel {
  let xx = max(0, min(rep.pixelsWide - 1, x))
  let yy = max(0, min(rep.pixelsHigh - 1, y))
  guard let c = rep.colorAt(x: xx, y: yy)?.usingColorSpace(.sRGB) else { return Pixel(r: 0, g: 0, b: 0, a: 0) }
  return Pixel(
    r: Int((c.redComponent * 255).rounded()),
    g: Int((c.greenComponent * 255).rounded()),
    b: Int((c.blueComponent * 255).rounded()),
    a: Int((c.alphaComponent * 255).rounded())
  )
}

private func stats(_ rep: NSBitmapImageRep) -> (opaque: Int, redish: Int, cyan: Int, bluish: Int) {
  var opaque = 0, redish = 0, cyan = 0, bluish = 0
  for y in 0..<rep.pixelsHigh {
    for x in 0..<rep.pixelsWide {
      let p = pixel(rep, x, y)
      if p.a > 24 { opaque += 1 }
      if p.a > 40 && p.r > p.g + 20 && p.r > p.b + 20 { redish += 1 }
      if p.a > 40 && p.g > p.r + 30 && p.b > p.r + 20 { cyan += 1 }
      if p.a > 40 && p.b > p.r + 30 && p.b > p.g + 20 { bluish += 1 }
    }
  }
  return (opaque, redish, cyan, bluish)
}

private func renderUnderNotch(
  look: SkinLook, state: String, size: Int = 200, notchHeight: Int = 40
) -> NSBitmapImageRep? {
  guard size > 0,
    let rep = NSBitmapImageRep(
      bitmapDataPlanes: nil,
      pixelsWide: size,
      pixelsHigh: size + notchHeight,
      bitsPerSample: 8,
      samplesPerPixel: 4,
      hasAlpha: true,
      isPlanar: false,
      colorSpaceName: .deviceRGB,
      bytesPerRow: 0,
      bitsPerPixel: 0
    ),
    let gfx = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
  NSGraphicsContext.saveGraphicsState()
  NSGraphicsContext.current = gfx
  let ctx = gfx.cgContext
  ctx.clear(CGRect(x: 0, y: 0, width: size, height: size + notchHeight))
  let face = CGRect(x: 0, y: 0, width: size, height: size)
  let notch = NotchGeometry(
    rect: CGRect(x: 0, y: CGFloat(size), width: CGFloat(size), height: CGFloat(notchHeight)))
  SkinGlyph.draw(in: ctx, rect: face, look: look, state: state, phase: 0.25, notch: notch)
  gfx.flushGraphics()
  NSGraphicsContext.restoreGraphicsState()
  return rep
}

final class SkinGlyphTests: XCTestCase {
  func testBehaviourParamsAreDecoded() throws {
    let pool = allSkins()
    let hal = try XCTUnwrap(pool["hal-9000"])
    XCTAssertEqual(hal.behaviours?.first?.id, "lens-glow")
    XCTAssertEqual(try XCTUnwrap(hal.behaviours?.first?.params?["radius"]?.doubleValue), 14, accuracy: 0.001)
    XCTAssertEqual(try XCTUnwrap(hal.behaviours?.first?.params?["glow"]?.doubleValue), 0.6, accuracy: 0.001)
    let look = SkinLook(skin: hal)
    XCTAssertEqual(try XCTUnwrap(look.behaviourParam("lens-glow", "glow")), 0.6, accuracy: 0.001)
    XCTAssertEqual(look.lookValue("bar", in: "listening"), "pulse")
    XCTAssertEqual(look.lookValue("bar", in: "thinking"), "spin")

    let ring = SkinManifest(
      id: "ring-test", name: "Ring", version: "0.0.1", description: nil,
      palette: ["ink": "#eef4f6", "accent": "#57d1c9", "accent-soft": "#57d1c933", "surface": "#0b1518d9"],
      states: ["listening": SkinState(look: ["bar": "wave", "ink": "var:accent"])],
      actions: nil,
      behaviours: [SkinBehaviour(id: "ring-dot", description: "test", params: ["radius": .number(6.5), "stroke": .number(1.5)])],
      voice: nil)
    let ringLook = SkinLook(skin: ring)
    XCTAssertEqual(try XCTUnwrap(ringLook.behaviourParam("ring-dot", "radius")), 6.5, accuracy: 0.001)
    XCTAssertEqual(ringLook.lookValue("bar", in: "listening"), "wave")
  }

  func testHal9000IsRingWithRedGlowInTheMiddle() throws {
    let look = SkinLook(skin: try XCTUnwrap(allSkins()["hal-9000"]))
    let rep = try XCTUnwrap(SkinGlyph.render(look: look, state: "idle", size: 128))
    let mid = 64
    let centre = pixel(rep, mid, mid)
    XCTAssertGreaterThan(centre.a, 180, "the eye's centre is lit")
    XCTAssertGreaterThan(centre.r, centre.g + 40, "the glow in the middle is red")
    XCTAssertGreaterThan(centre.r, centre.b + 40, "the glow in the middle is red")
    XCTAssertEqual(pixel(rep, 2, 2).a, 0)
    let ring = pixel(rep, mid + Int(0.45 * 128), mid)
    XCTAssertGreaterThan(ring.a, 60, "the outer ring is drawn")
    XCTAssertGreaterThan(ring.r, ring.g + 40, "the ring is accent red")
    let s = stats(rep)
    XCTAssertGreaterThan(s.redish, 1500, "a red face, not a grey one")
    XCTAssertEqual(s.cyan, 0)
    XCTAssertEqual(s.bluish, 0)
  }

  func testHalOuterRingTurnsGrayWhenMuted() throws {
    let look = SkinLook(skin: try XCTUnwrap(allSkins()["hal-9000"]))
    let live = try XCTUnwrap(SkinGlyph.render(look: look, state: "idle", size: 128, muted: false))
    let muted = try XCTUnwrap(SkinGlyph.render(look: look, state: "idle", size: 128, muted: true))
    let mid = 64
    let ringX = mid + Int(0.45 * 128)
    let liveRing = pixel(live, ringX, mid)
    let mutedRing = pixel(muted, ringX, mid)
    XCTAssertGreaterThan(liveRing.a, 60, "the unmuted outer ring is drawn")
    XCTAssertGreaterThan(liveRing.r, liveRing.b + 40, "the unmuted ring is accent red")
    XCTAssertGreaterThan(mutedRing.a, 60, "the muted outer ring is drawn")
    XCTAssertLessThan(abs(mutedRing.r - mutedRing.g), 20, "the muted outer ring is neutral grey, not blue")
    XCTAssertLessThan(abs(mutedRing.g - mutedRing.b), 20, "the muted outer ring is neutral grey, not blue")
    XCTAssertGreaterThan(mutedRing.g, 60, "the muted grey ring is visible, not black")
    let centre = pixel(muted, mid, mid)
    XCTAssertGreaterThan(centre.r, centre.b + 40, "the centre glow stays red while muted")
  }

  func testCylonScannerBarSweepsAcrossTheVisor() throws {
    let look = SkinLook(skin: try XCTUnwrap(allSkins()["cylon"]))
    XCTAssertEqual(SkinGlyph.family(look, state: "idle"), .cylon)
    func redPeakX(_ rep: NSBitmapImageRep) -> Double {
      var best = -1.0, bestX = -1.0
      for x in 0..<rep.pixelsWide {
        var col = 0.0
        for y in 0..<rep.pixelsHigh {
          let p = pixel(rep, x, y)
          if p.a > 60 && p.r > p.g + 25 && p.r > p.b + 25 { col += Double(p.r - max(p.g, p.b)) }
        }
        if col > best { best = col; bestX = Double(x) }
      }
      return bestX
    }
    let right = try XCTUnwrap(SkinGlyph.render(look: look, state: "idle", phase: 0.25, size: 128))
    let left = try XCTUnwrap(SkinGlyph.render(look: look, state: "idle", phase: 0.75, size: 128))
    let mid = 64.0
    XCTAssertGreaterThan(stats(right).redish, 150, "the cylon face is red")
    XCTAssertGreaterThan(redPeakX(right), mid + 15, "phase 0.25 puts the scanner bar on the right")
    XCTAssertLessThan(redPeakX(left), mid - 15, "phase 0.75 puts the scanner bar on the left")
    XCTAssertGreaterThan(stats(right).opaque, 2000)
    XCTAssertEqual(pixel(right, 2, 2).a, 0)
    let silent = try XCTUnwrap(SkinGlyph.render(look: look, state: "listening", level: 0, phase: 0.25, size: 128))
    let loud = try XCTUnwrap(SkinGlyph.render(look: look, state: "listening", level: 0.9, phase: 0.25, size: 128))
    XCTAssertGreaterThan(stats(loud).redish, stats(silent).redish, "the sweep brightens with the audio level")
    let thinking = try XCTUnwrap(SkinGlyph.render(look: look, state: "thinking", phase: 0.25, size: 128))
    XCTAssertNotEqual(right.tiffRepresentation, thinking.tiffRepresentation)
  }

  func testNotchPodIsACapWithTwoCyanEyes() throws {
    let look = SkinLook(skin: try XCTUnwrap(allSkins()["notch-pod"]))
    XCTAssertEqual(SkinGlyph.family(look, state: "idle"), .notchPod)
    let idle = try XCTUnwrap(SkinGlyph.render(look: look, state: "idle", phase: 0.25, size: 128))
    let s = stats(idle)
    XCTAssertGreaterThan(s.cyan, 120, "the two cyan eye bars are drawn")
    XCTAssertGreaterThan(s.opaque, 5000, "the pod body is drawn")
    XCTAssertGreaterThan(pixel(idle, 64, 1).a, 200, "the pod meets the notch at the top edge")
    XCTAssertEqual(pixel(idle, 2, 126).a, 0, "below the chin the face is clear")
    XCTAssertEqual(pixel(idle, 126, 126).a, 0, "below the chin the face is clear")
    func cyanInColumns(_ rep: NSBitmapImageRep, from: Int, to: Int) -> Int {
      var n = 0
      for x in from..<to {
        for y in 0..<rep.pixelsHigh {
          let p = pixel(rep, x, y)
          if p.a > 60 && p.g > p.r + 30 && p.b > p.r + 20 { n += 1 }
        }
      }
      return n
    }
    let leftEye = cyanInColumns(idle, from: 30, to: 58)
    let rightEye = cyanInColumns(idle, from: 70, to: 98)
    XCTAssertGreaterThan(leftEye, 10, "a cyan eye bar left of centre")
    XCTAssertGreaterThan(rightEye, 10, "a cyan eye bar right of centre")
    let quiet = try XCTUnwrap(SkinGlyph.render(look: look, state: "listening", level: 0, phase: 0.25, size: 128))
    let loud = try XCTUnwrap(SkinGlyph.render(look: look, state: "listening", level: 0.9, phase: 0.25, size: 128))
    XCTAssertGreaterThan(stats(loud).cyan, stats(quiet).cyan, "the eyes brighten and lengthen with the audio level")
    let scanA = try XCTUnwrap(SkinGlyph.render(look: look, state: "thinking", phase: 0.25, size: 128))
    let scanB = try XCTUnwrap(SkinGlyph.render(look: look, state: "thinking", phase: 0.75, size: 128))
    let aL = cyanInColumns(scanA, from: 30, to: 58)
    let aR = cyanInColumns(scanA, from: 70, to: 98)
    let bL = cyanInColumns(scanB, from: 30, to: 58)
    let bR = cyanInColumns(scanB, from: 70, to: 98)
    XCTAssertGreaterThan(aL, aR, "thinking scans: the left eye leads at phase 0.25")
    XCTAssertGreaterThan(bR, bL, "thinking scans: the right eye leads at phase 0.75")
    let acting = try XCTUnwrap(SkinGlyph.render(look: look, state: "acting", phase: 0.25, size: 128))
    XCTAssertNotEqual(idle.tiffRepresentation, loud.tiffRepresentation)
    XCTAssertNotEqual(idle.tiffRepresentation, scanA.tiffRepresentation)
    XCTAssertNotEqual(scanA.tiffRepresentation, acting.tiffRepresentation)
  }

  func testNotchSkinsFitUnderTheNotchInPitchBlack() throws {
    for id in ["notch-pod", "notch-drop", "notch-wings"] {
      let look = SkinLook(skin: try XCTUnwrap(allSkins()[id]))
      let rep = try XCTUnwrap(renderUnderNotch(look: look, state: "idle", size: 200))
      for (x, y) in [(1, 33), (0, 37), (198, 33), (199, 37), (100, 2)] {
        let p = pixel(rep, x, y)
        XCTAssertEqual(p.a, 255, "\(id): the notch cover fills the notch's corner (\(x),\(y))")
        XCTAssertEqual(max(p.r, max(p.g, p.b)), 0, "\(id): the notch cover is pitch black")
      }
      XCTAssertGreaterThan(pixel(rep, 100, 42).a, 200, "\(id): the body meets the notch underside")
    }
    let pod = SkinLook(skin: try XCTUnwrap(allSkins()["notch-pod"]))
    let podIdle = try XCTUnwrap(renderUnderNotch(look: pod, state: "idle", size: 200))
    XCTAssertGreaterThan(pixel(podIdle, 2, 46).a, 200, "notch-pod: the pod's top edge is the notch width (left)")
    XCTAssertGreaterThan(pixel(podIdle, 197, 46).a, 200, "notch-pod: the pod's top edge is the notch width (right)")
    let podBody = pixel(podIdle, 20, 55)
    XCTAssertEqual(max(podBody.r, max(podBody.g, podBody.b)), 0, "notch-pod: the body is pitch black")
  }

  func testNotchDropIsTheReferenceArtworkWithALiquidGrowth() throws {
    let skin = try XCTUnwrap(allSkins()["notch-drop"])
    let look = SkinLook(skin: skin)
    XCTAssertEqual(SkinGlyph.family(look, state: "idle"), .faceArtwork)
    let restPath = try XCTUnwrap(look.face?.idle, "the resting (compact) artwork")
    let awakePath = try XCTUnwrap(look.face?.image)
    XCTAssertTrue(restPath.hasSuffix("skins/notch-drop/face-compact.png"), restPath)
    XCTAssertTrue(awakePath.hasSuffix("skins/notch-drop/face-expanded.png"), awakePath)
    XCTAssertEqual(try XCTUnwrap(skin.slot?.span), 1.0, accuracy: 0.001, "the awake slot is the notch width")
    XCTAssertEqual(try XCTUnwrap(look.face?.idleSpan), 1.077, accuracy: 0.001, "the compact tab is its own 1.077 notch widths")
    XCTAssertEqual(try XCTUnwrap(SkinGlyph.faceAspect(awakePath)), 660.0 / 804.0, accuracy: 0.01, "the expanded cutout's aspect")
    func topRowSpan(_ path: String) -> CGFloat {
      guard let cg = SkinGlyph.faceImage(path),
            let top = cg.cropping(to: CGRect(x: 0, y: 0, width: cg.width, height: 1)) else { return 0 }
      let w = top.width
      var buf = [UInt8](repeating: 0, count: w * 4)
      guard let c = CGContext(data: &buf, width: w, height: 1, bitsPerComponent: 8, bytesPerRow: w * 4,
                              space: CGColorSpaceCreateDeviceRGB(),
                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return 0 }
      c.draw(top, in: CGRect(x: 0, y: 0, width: w, height: 1))
      var lo = w, hi = -1
      for x in 0..<w where buf[x * 4 + 3] > 96 { if x < lo { lo = x }; if x > hi { hi = x } }
      return hi >= lo ? CGFloat(hi - lo + 1) / CGFloat(w) : 0
    }
    XCTAssertGreaterThan(topRowSpan(awakePath), 0.98, "the expanded artwork's top row spans the notch width")
    let h = 165
    let compact = try XCTUnwrap(SkinGlyph.render(look: look, state: "idle", phase: 0.25, size: 128, height: h, morph: 0))
    let expanded = try XCTUnwrap(SkinGlyph.render(look: look, state: "listening", level: 0.8, phase: 0.25, size: 128, height: h, morph: 1))
    func opaqueColumns(_ rep: NSBitmapImageRep, row: Int) -> Int {
      var n = 0
      for x in 0..<rep.pixelsWide where pixel(rep, x, row).a > 40 { n += 1 }
      return n
    }
    XCTAssertEqual(opaqueColumns(compact, row: 2), compact.pixelsWide,
                   "the compact tab stays notch-wide — wider than the scaled-down slot")
    XCTAssertGreaterThan(pixel(compact, 64, 3).a, 100, "the compact tab meets the notch at the top edge")
    XCTAssertEqual(pixel(compact, 64, 90).a, 0, "the compact tab is shallow — the body below stays clear")
    XCTAssertGreaterThan(stats(compact).opaque, 400)
    XCTAssertGreaterThan(stats(compact).bluish, 10, "the blue eye dots are drawn")
    XCTAssertGreaterThan(pixel(expanded, 64, 150).a, 40, "the expanded pod extends down")
    XCTAssertGreaterThan(stats(expanded).opaque, stats(compact).opaque)
    XCTAssertGreaterThan(stats(expanded).bluish, 200, "the visor eyes and mouth glow blue")
    func greenPixels(_ rep: NSBitmapImageRep) -> Int {
      var n = 0
      for y in 0..<rep.pixelsHigh {
        for x in 0..<rep.pixelsWide {
          let p = pixel(rep, x, y)
          if p.a > 40 && p.g > p.r + 25 && p.g > p.b + 5 { n += 1 }
        }
      }
      return n
    }
    XCTAssertGreaterThan(greenPixels(compact), 0, "the green camera LED is drawn (compact)")
    XCTAssertLessThan(greenPixels(compact), 120, "the green LED is a pinpoint")
    XCTAssertGreaterThan(greenPixels(expanded), 0, "the green camera LED is drawn (expanded)")
    XCTAssertLessThan(greenPixels(expanded), 120, "the green LED is a pinpoint")
    let quiet = try XCTUnwrap(SkinGlyph.render(look: look, state: "listening", level: 0, phase: 0.25, size: 128, height: h))
    let loud = try XCTUnwrap(SkinGlyph.render(look: look, state: "listening", level: 0.9, phase: 0.25, size: 128, height: h))
    XCTAssertGreaterThan(stats(loud).bluish, stats(quiet).bluish, "the mouth and eyes follow the audio level")
    XCTAssertNotEqual(quiet.tiffRepresentation, loud.tiffRepresentation)
    let thinking = try XCTUnwrap(SkinGlyph.render(look: look, state: "thinking", phase: 0.25, size: 128, height: h))
    let acting = try XCTUnwrap(SkinGlyph.render(look: look, state: "acting", phase: 0.25, size: 128, height: h))
    XCTAssertNotEqual(expanded.tiffRepresentation, thinking.tiffRepresentation, "listening and thinking differ")
    XCTAssertNotEqual(thinking.tiffRepresentation, acting.tiffRepresentation, "thinking and acting differ")
    func lowestOpaqueRow(_ rep: NSBitmapImageRep) -> Int {
      var lo = 0
      for y in 0..<rep.pixelsHigh {
        for x in 0..<rep.pixelsWide where pixel(rep, x, y).a > 40 { lo = y; break }
      }
      return lo
    }
    let half = try XCTUnwrap(SkinGlyph.render(look: look, state: "listening", level: 0.8, phase: 0.25, size: 128, height: h, morph: 0.45))
    XCTAssertGreaterThan(lowestOpaqueRow(half), lowestOpaqueRow(compact), "the drop has grown past the resting tab")
    XCTAssertLessThan(lowestOpaqueRow(half), lowestOpaqueRow(expanded), "the drop has not yet reached the full pod")
    XCTAssertNotEqual(half.tiffRepresentation, expanded.tiffRepresentation)
    let small = try XCTUnwrap(SkinGlyph.render(look: look, state: "idle", size: 18))
    XCTAssertGreaterThan(stats(small).opaque, 10)
  }

  func testNotchDropUnderLightIsAMicPickupThatVibratesDownwardOnly() throws {
    let skin = try XCTUnwrap(allSkins()["notch-drop"])
    let look = SkinLook(skin: skin)
    let h = 165
    func bluish(_ rep: NSBitmapImageRep, rows: Range<Int>) -> Int {
      var n = 0
      for y in rows {
        for x in 0..<rep.pixelsWide {
          let p = pixel(rep, x, y)
          if p.a > 40 && p.b > p.r + 30 && p.b > p.g + 20 { n += 1 }
        }
      }
      return n
    }
    func sameRows(_ a: NSBitmapImageRep, _ b: NSBitmapImageRep, rows: Range<Int>) -> Bool {
      for y in rows {
        for x in 0..<a.pixelsWide {
          let p = pixel(a, x, y), q = pixel(b, x, y)
          if p.r != q.r || p.g != q.g || p.b != q.b || p.a != q.a { return false }
        }
      }
      return true
    }
    let quiet = try XCTUnwrap(SkinGlyph.render(look: look, state: "idle", level: 0, phase: 0.1, size: 128, height: h, morph: 0))
    let loud = try XCTUnwrap(SkinGlyph.render(look: look, state: "idle", level: 0.8, phase: 0.1, size: 128, height: h, morph: 0))
    let loud2 = try XCTUnwrap(SkinGlyph.render(look: look, state: "idle", level: 0.8, phase: 0.55, size: 128, height: h, morph: 0))
    XCTAssertEqual(bluish(quiet, rows: 30..<60), 0, "the silent compact tab draws no pickup below it")
    XCTAssertGreaterThan(bluish(loud, rows: 30..<60), 12, "the blue under-light vibrates below the tab while he speaks")
    XCTAssertTrue(sameRows(loud, quiet, rows: 0..<18), "the pickup never rises up over the notch skin")
    func interiorDark(_ rep: NSBitmapImageRep, rows: Range<Int>) -> Int {
      var n = 0
      for x in 16..<112 {
        var any = false
        for y in rows {
          let p = pixel(rep, x, y)
          if p.a > 40 && p.b > p.r + 30 && p.b > p.g + 20 { any = true; break }
        }
        if !any { n += 1 }
      }
      return n
    }
    XCTAssertEqual(interiorDark(quiet, rows: 18..<29), 0,
                   "the silent tab's rim glow is a continuous line — no dark gaps")
    XCTAssertLessThan(bluish(loud, rows: 18..<29), bluish(quiet, rows: 18..<29) / 2,
                      "no static line/light beyond the wave: the rim glow is off while the waveform is drawn")
    XCTAssertGreaterThan(interiorDark(loud, rows: 18..<29), 0,
                         "where the wave is away from the line the rim band is a dark spot")
    func changedCols(_ a: NSBitmapImageRep, _ b: NSBitmapImageRep, rows: Range<Int>) -> Int {
      var n = 0
      for x in 0..<a.pixelsWide {
        for y in rows {
          let p = pixel(a, x, y), q = pixel(b, x, y)
          if p.r != q.r || p.g != q.g || p.b != q.b || p.a != q.a { n += 1; break }
        }
      }
      return n
    }
    XCTAssertGreaterThan(changedCols(loud, quiet, rows: 25..<29), 96,
                         "the entire light line is the waveform — it changes along its whole width")
    XCTAssertGreaterThan(changedCols(loud, quiet, rows: 29..<60), 40,
                         "the waveform dips below the tab across the line, not just its centre")
    XCTAssertNotEqual(loud.tiffRepresentation, loud2.tiffRepresentation, "the pickup vibrates with the phase")
    let wq = try XCTUnwrap(SkinGlyph.render(look: look, state: "listening", level: 0, phase: 0.1, size: 128, height: h, morph: 1))
    let wl = try XCTUnwrap(SkinGlyph.render(look: look, state: "listening", level: 0.8, phase: 0.1, size: 128, height: h, morph: 1))
    let wl2 = try XCTUnwrap(SkinGlyph.render(look: look, state: "listening", level: 0.8, phase: 0.55, size: 128, height: h, morph: 1))
    XCTAssertEqual(bluish(wl, rows: 152..<165), 0,
                   "the expanded pod draws no mouth pickup hanging below the mouth line")
    XCTAssertEqual(wl.tiffRepresentation, wl2.tiffRepresentation,
                   "the expanded pod's mouth does not drift with the phase — no waveform")
    XCTAssertGreaterThan(bluish(wl, rows: 120..<160), bluish(wq, rows: 120..<160),
                         "the expanded pod's mouth glow follows the audio level")
  }

  func testNotchDropCompactVariantNeverExpandsButBecomesActive() throws {
    let skin = try XCTUnwrap(allSkins()["notch-drop-compact"])
    let look = SkinLook(skin: skin)
    XCTAssertEqual(look.face?.expand, false)
    XCTAssertEqual(look.faceExpands, false)
    XCTAssertEqual(SkinGlyph.family(look, state: "idle"), .faceArtwork)
    let h = 165
    func bluish(_ rep: NSBitmapImageRep, rows: Range<Int>) -> Int {
      var n = 0
      for y in rows {
        for x in 0..<rep.pixelsWide {
          let p = pixel(rep, x, y)
          if p.a > 40 && p.b > p.r + 30 && p.b > p.g + 20 { n += 1 }
        }
      }
      return n
    }
    func sameRows(_ a: NSBitmapImageRep, _ b: NSBitmapImageRep, rows: Range<Int>) -> Bool {
      for y in rows {
        for x in 0..<a.pixelsWide {
          let p = pixel(a, x, y), q = pixel(b, x, y)
          if p.r != q.r || p.g != q.g || p.b != q.b || p.a != q.a { return false }
        }
      }
      return true
    }
    let idle = try XCTUnwrap(SkinGlyph.render(look: look, state: "idle", level: 0, phase: 0.1, size: 128, height: h))
    let listening = try XCTUnwrap(SkinGlyph.render(look: look, state: "listening", level: 0, phase: 0.1, size: 128, height: h))
    XCTAssertEqual(pixel(listening, 64, 90).a, 0, "listening never expands to the pod")
    XCTAssertEqual(pixel(listening, 64, 150).a, 0, "the drop does not grow — the body below stays clear")
    let forced = try XCTUnwrap(SkinGlyph.render(look: look, state: "listening", level: 0, phase: 0.1, size: 128, height: h, morph: 1))
    XCTAssertEqual(pixel(forced, 64, 150).a, 0, "face.expand false ignores the morph")
    XCTAssertEqual(pixel(forced, 64, 90).a, 0, "face.expand false ignores the morph (body)")
    XCTAssertNotEqual(listening.tiffRepresentation, idle.tiffRepresentation,
                      "listening paints the compact tab differently from idle")
    XCTAssertEqual(bluish(idle, rows: 30..<60), 0, "silent: no pickup")
    let loud = try XCTUnwrap(SkinGlyph.render(look: look, state: "listening", level: 0.8, phase: 0.1, size: 128, height: h))
    XCTAssertGreaterThan(bluish(loud, rows: 30..<60), 12, "the under-lip pickup vibrates downward while speaking")
    let idleQuiet = try XCTUnwrap(SkinGlyph.render(look: look, state: "idle", level: 0, phase: 0.1, size: 128, height: h))
    let idleLoud = try XCTUnwrap(SkinGlyph.render(look: look, state: "idle", level: 0.8, phase: 0.1, size: 128, height: h))
    XCTAssertTrue(sameRows(idleLoud, idleQuiet, rows: 0..<18), "the pickup never rises over the notch skin")
    XCTAssertLessThan(bluish(idleLoud, rows: 18..<29), bluish(idleQuiet, rows: 18..<29) / 2,
                      "no static line/light beyond the wave on notch-drop-compact either")
    let expandable = try XCTUnwrap(allSkins()["notch-drop"])
    let expLook = SkinLook(skin: expandable)
    XCTAssertEqual(expLook.faceExpands, true)
    let exp = try XCTUnwrap(SkinGlyph.render(look: expLook, state: "listening", level: 0.8, phase: 0.1, size: 128, height: h))
    XCTAssertGreaterThan(pixel(exp, 64, 150).a, 40, "notch-drop still expands to the awake pod")
  }

  func testNotchDropCompactMutedRimLineIsDimmer() throws {
    let skin = try XCTUnwrap(allSkins()["notch-drop-compact"])
    let look = SkinLook(skin: skin)
    let h = 165
    func rimBrightness(_ rep: NSBitmapImageRep) -> Double {
      var sum = 0.0
      for y in 18..<29 {
        for x in 0..<rep.pixelsWide {
          let p = pixel(rep, x, y)
          sum += Double(p.r + p.g + p.b)
        }
      }
      return sum
    }
    let unmuted = try XCTUnwrap(SkinGlyph.render(look: look, state: "idle", level: 0, phase: 0.1, size: 128, height: h))
    let muted = try XCTUnwrap(SkinGlyph.render(look: look, state: "idle", level: 0, phase: 0.1, size: 128, height: h, muted: true))
    XCTAssertLessThan(rimBrightness(muted), rimBrightness(unmuted) * 0.6,
                      "the muted compact tab's under-lip line is dimmer")
    XCTAssertGreaterThan(rimBrightness(muted), 0, "the muted rim line is still drawn — dim, not gone")
    for y in 0..<18 {
      for x in 0..<128 {
        let p = pixel(muted, x, y), q = pixel(unmuted, x, y)
        XCTAssertTrue(p.r == q.r && p.g == q.g && p.b == q.b,
                      "the mute dim stays on the rim band — row \(y) x \(x)")
      }
    }
  }

  func testNotchDropCompactHoverGlowCoversTheWholeTab() throws {
    let skin = try XCTUnwrap(allSkins()["notch-drop-compact"])
    let look = SkinLook(skin: skin)
    let h = 165
    func lum(_ rep: NSBitmapImageRep, x0: Int, x1: Int, rows: Range<Int>) -> Int {
      var s = 0
      for y in rows { for x in x0..<x1 { let p = pixel(rep, x, y); s += p.r + p.g + p.b } }
      return s
    }
    let idle = try XCTUnwrap(SkinGlyph.render(look: look, state: "idle", level: 0, phase: 0.1, size: 128, height: h))
    let hover = try XCTUnwrap(SkinGlyph.render(look: look, state: "idle", level: 0, phase: 0.1, size: 128, height: h, hoverU: 0.5))
    let hoverRight = try XCTUnwrap(SkinGlyph.render(look: look, state: "idle", level: 0, phase: 0.1, size: 128, height: h, hoverU: 0.72))
    var band = 0
    for y in 19..<22 {
      for x in 8..<120 {
        let p = pixel(idle, x, y)
        if p.a > 40 && p.b > p.r + 20 { band += 1 }
      }
    }
    XCTAssertGreaterThan(band, 50, "the resting underlight band is drawn again (the previous look)")
    XCTAssertGreaterThan(lum(hover, x0: 30, x1: 98, rows: 4..<15), lum(idle, x0: 30, x1: 98, rows: 4..<15),
                         "hovering glows all over the avatar notch, not just the line")
    XCTAssertGreaterThan(lum(hover, x0: 40, x1: 56, rows: 4..<15), lum(hoverRight, x0: 40, x1: 56, rows: 4..<15))
    XCTAssertGreaterThan(lum(hoverRight, x0: 80, x1: 96, rows: 4..<15), lum(hover, x0: 80, x1: 96, rows: 4..<15))
  }

  func testNotchWingsDrawsTheReferenceArtworkInAWideSlot() throws {
    let skin = try XCTUnwrap(allSkins()["notch-wings"])
    let look = SkinLook(skin: skin)
    XCTAssertEqual(SkinGlyph.family(look, state: "idle"), .faceArtwork, "the shipped skin draws its own artwork")
    let path = try XCTUnwrap(look.face?.image, "face.image resolved against the skin's dir")
    XCTAssertTrue(path.hasSuffix("skins/notch-wings/face.png"), path)
    XCTAssertTrue(FileManager.default.fileExists(atPath: path), "the artwork is on disk")
    let aspect = try XCTUnwrap(SkinGlyph.faceAspect(path))
    XCTAssertEqual(aspect, 888.0 / 88.0, accuracy: 0.05, "the cutout is the reference glyph band")
    XCTAssertEqual(try XCTUnwrap(skin.slot?.span), 5.38, accuracy: 0.001, "the wings span 5.38 notch widths")
    let screen = try XCTUnwrap(NSScreen.main ?? NSScreen.screens.first)
    let w = MuteBubblePanel.slotWidth(for: look, screen: screen)
    let h = MuteBubblePanel.slotHeight(for: look, screen: screen)
    XCTAssertEqual(h, (w / aspect).rounded(), accuracy: 1.0, "the slot is as tall as the artwork's aspect")
    if let notch = MuteBubblePanel.notchWidth(for: screen) {
      XCTAssertEqual(w, (notch * 5.38).rounded(), accuracy: 1.0, "slot width = 5.38 × the notch")
      XCTAssertLessThan(h, 200, "a wide, short slot — not a square")
    }
    let idle = try XCTUnwrap(SkinGlyph.render(look: look, state: "idle", phase: 0.25, size: 888))
    XCTAssertEqual(idle.pixelsWide, 888)
    XCTAssertEqual(idle.pixelsHigh, 88)
    let s = stats(idle)
    XCTAssertGreaterThan(s.opaque, 20000, "the wings + pod are drawn")
    XCTAssertGreaterThan(s.cyan, 200, "the cyan eyes and the under-edge are drawn")
    XCTAssertGreaterThan(s.bluish, 500, "the sky-blue chrome is drawn")
    XCTAssertGreaterThan(pixel(idle, 444, 3).a, 200, "the pod/edge meets the notch at the top edge")
    func opaqueInColumns(_ rep: NSBitmapImageRep, from: Int, to: Int) -> Int {
      var n = 0
      for x in from..<to {
        for y in 0..<rep.pixelsHigh {
          if pixel(rep, x, y).a > 24 { n += 1 }
        }
      }
      return n
    }
    XCTAssertGreaterThan(opaqueInColumns(idle, from: 8, to: 40), 100, "the left wing reaches the edge")
    XCTAssertGreaterThan(opaqueInColumns(idle, from: 848, to: 880), 100, "the right wing reaches the edge")
    func bright(_ rep: NSBitmapImageRep, _ x0: Int, _ x1: Int, _ y0: Int, _ y1: Int) -> Int {
      var n = 0
      for x in x0..<x1 {
        for y in y0..<y1 {
          let p = pixel(rep, x, y)
          if p.a > 60 && p.g > p.r + 30 && p.b > p.r + 20 { n += 1 }
        }
      }
      return n
    }
    XCTAssertGreaterThan(bright(idle, 400, 440, 55, 75), 5, "a cyan eye left of centre")
    XCTAssertGreaterThan(bright(idle, 448, 488, 55, 75), 5, "a cyan eye right of centre")
    let quiet = try XCTUnwrap(SkinGlyph.render(look: look, state: "listening", level: 0, phase: 0.25, size: 888))
    let loud = try XCTUnwrap(SkinGlyph.render(look: look, state: "listening", level: 0.9, phase: 0.25, size: 888))
    XCTAssertGreaterThan(stats(loud).cyan, stats(quiet).cyan, "the eyes brighten with the audio level")
    XCTAssertNotEqual(quiet.tiffRepresentation, loud.tiffRepresentation)
    let thinking = try XCTUnwrap(SkinGlyph.render(look: look, state: "thinking", phase: 0.25, size: 888))
    let acting = try XCTUnwrap(SkinGlyph.render(look: look, state: "acting", phase: 0.25, size: 888))
    XCTAssertNotEqual(idle.tiffRepresentation, loud.tiffRepresentation)
    XCTAssertNotEqual(idle.tiffRepresentation, thinking.tiffRepresentation)
    XCTAssertNotEqual(thinking.tiffRepresentation, acting.tiffRepresentation)
    let scanA = try XCTUnwrap(SkinGlyph.render(look: look, state: "thinking", phase: 0.25, size: 888))
    let scanB = try XCTUnwrap(SkinGlyph.render(look: look, state: "thinking", phase: 0.75, size: 888))
    func delta(_ a: NSBitmapImageRep, _ b: NSBitmapImageRep, _ x0: Int, _ x1: Int) -> Int {
      var n = 0
      for x in x0..<x1 {
        for y in 0..<a.pixelsHigh {
          n += pixel(a, x, y).b - pixel(b, x, y).b
        }
      }
      return n
    }
    XCTAssertGreaterThan(delta(scanA, scanB, 120, 380), 0, "thinking sweeps left → right: phase 0.25 lights the left")
    XCTAssertGreaterThan(delta(scanB, scanA, 508, 768), 0, "thinking sweeps left → right: phase 0.75 lights the right")
  }

  func testNotchWingsWithoutArtworkFallsBackToTheDrawnFace() throws {
    let shipped = try XCTUnwrap(allSkins()["notch-wings"])
    let drawn = SkinManifest(
      id: shipped.id, name: shipped.name, version: shipped.version, description: shipped.description,
      palette: shipped.palette, states: shipped.states, actions: shipped.actions,
      behaviours: shipped.behaviours, voice: shipped.voice, slot: shipped.slot, face: nil)
    let look = SkinLook(skin: drawn)
    XCTAssertEqual(SkinGlyph.family(look, state: "idle"), .notchWings)
    let idle = try XCTUnwrap(SkinGlyph.render(look: look, state: "idle", phase: 0.25, size: 128))
    XCTAssertGreaterThan(stats(idle).opaque, 800, "the drawn pod + wings render")
  }

  func testAudioLevelBrightensAndSwellsTheHalFace() throws {
    let look = SkinLook(skin: try XCTUnwrap(allSkins()["hal-9000"]))
    let silent = try XCTUnwrap(SkinGlyph.render(look: look, state: "listening", level: 0, phase: 0.25, size: 128))
    let loud = try XCTUnwrap(SkinGlyph.render(look: look, state: "listening", level: 0.9, phase: 0.25, size: 128))
    XCTAssertGreaterThan(stats(loud).redish, stats(silent).redish, "the glow grows with the level")
    XCTAssertGreaterThan(stats(loud).opaque, stats(silent).opaque, "the ring swells with the level")
    let other = try XCTUnwrap(SkinGlyph.render(look: look, state: "listening", level: 0.9, phase: 0.6, size: 128))
    XCTAssertNotEqual(loud.tiffRepresentation, other.tiffRepresentation, "the animation phase changes the face")
  }

  func testRingDotIsTealRingAndDotWithAWaveformWhileListening() throws {
    let skin = SkinManifest(
      id: "ring-test", name: "Ring", version: "0.0.1", description: nil,
      palette: ["ink": "#eef4f6", "ink-dim": "#8fa3ad", "accent": "#57d1c9", "accent-soft": "#57d1c933", "surface": "#0b1518d9"],
      states: [
        "idle": SkinState(look: ["bar": "dot", "ink": "var:ink-dim"]),
        "listening": SkinState(look: ["wave": "bars", "bar": "wave", "ink": "var:accent"]),
      ],
      actions: nil,
      behaviours: [SkinBehaviour(id: "ring-dot", description: "test", params: ["radius": .number(6.5), "stroke": .number(1.5)])],
      voice: nil)
    let look = SkinLook(skin: skin)
    let idle = try XCTUnwrap(SkinGlyph.render(look: look, state: "idle", size: 128))
    let idleCentre = pixel(idle, 64, 64)
    XCTAssertLessThan(abs(idleCentre.g - idleCentre.r), 45, "idle dot is ink-dim, not the teal accent")
    let listening = try XCTUnwrap(SkinGlyph.render(look: look, state: "listening", level: 0.8, phase: 0.25, size: 128))
    let centre = pixel(listening, 64, 64)
    XCTAssertGreaterThan(centre.g, centre.r + 30, "listening draws the teal waveform bars")
    XCTAssertGreaterThan(centre.b, centre.r + 20)
    XCTAssertGreaterThan(stats(listening).cyan, 800)
    XCTAssertEqual(stats(listening).redish, 0)
  }

  func testDefaultIsABlueReticle() throws {
    let look = SkinLook(skin: try XCTUnwrap(allSkins()["default"]))
    let acting = try XCTUnwrap(SkinGlyph.render(look: look, state: "acting", size: 128))
    let centre = pixel(acting, 64, 64)
    XCTAssertGreaterThan(centre.b, centre.r + 30, "the default skin's accent is blue")
    XCTAssertGreaterThan(stats(acting).bluish, 800)
    let tick = pixel(acting, 64, 64 + Int(Double(64) * 0.72 * 0.90))
    XCTAssertGreaterThan(tick.a, 30, "a reticle tick sits at the ring's edge")
  }

  func testStatesDrawDifferentFaces() throws {
    let pool = allSkins()
    for id in ["hal-9000", "cylon", "default", "skysuit-demo"] {
      let look = SkinLook(skin: try XCTUnwrap(pool[id]))
      let idle = try XCTUnwrap(SkinGlyph.render(look: look, state: "idle", size: 64))
      let listening = try XCTUnwrap(SkinGlyph.render(look: look, state: "listening", level: 0.5, size: 64))
      let thinking = try XCTUnwrap(SkinGlyph.render(look: look, state: "thinking", phase: 0.25, size: 64))
      XCTAssertGreaterThan(stats(listening).opaque, 0, "\(id): listening draws something")
      XCTAssertGreaterThan(stats(thinking).opaque, 0, "\(id): thinking draws something")
      XCTAssertNotEqual(idle.tiffRepresentation, listening.tiffRepresentation, "\(id): idle and listening differ")
      XCTAssertNotEqual(listening.tiffRepresentation, thinking.tiffRepresentation, "\(id): listening and thinking differ")
    }
  }

  func testSkysuitDemoGenericTokensRender() throws {
    let look = SkinLook(skin: try XCTUnwrap(allSkins()["skysuit-demo"]))
    XCTAssertEqual(SkinGlyph.family(look, state: "listening"), .generic)
    let wave = try XCTUnwrap(SkinGlyph.render(look: look, state: "listening", level: 0.8, size: 64))
    XCTAssertGreaterThan(stats(wave).opaque, 20)
    let box = try XCTUnwrap(SkinGlyph.render(look: look, state: "acting", size: 64))
    XCTAssertEqual(pixel(box, 32, 32).a, 0)
    XCTAssertGreaterThan(stats(box).opaque, 40)
  }

  func testMenuBarIconUsesTheSkinNotATemplate() throws {
    let look = SkinLook(skin: try XCTUnwrap(allSkins()["hal-9000"]))
    let icon = MenuBarIcon.image(look: look, state: "idle")
    XCTAssertFalse(icon.isTemplate, "a coloured skin face must not be a template (the menu bar would tint it monochrome)")
    let fallback = MenuBarIcon.image()
    XCTAssertTrue(fallback.isTemplate)
  }

  func testLensFocusMovesTheElementAndTightensTheSpecular() throws {
    let look = SkinLook(skin: try XCTUnwrap(allSkins()["hal-9000"]))
    let far = try XCTUnwrap(SkinGlyph.render(look: look, state: "idle", phase: 0.25, size: 256, focus: 0))
    let mid = try XCTUnwrap(SkinGlyph.render(look: look, state: "idle", phase: 0.25, size: 256, focus: 0.5))
    let near = try XCTUnwrap(SkinGlyph.render(look: look, state: "idle", phase: 0.25, size: 256, focus: 1))
    XCTAssertNotEqual(far.tiffRepresentation, near.tiffRepresentation, "focus changes the lens")
    XCTAssertNotEqual(mid.tiffRepresentation, near.tiffRepresentation)
    func whitePixels(_ rep: NSBitmapImageRep) -> Int {
      var n = 0
      for y in 0..<rep.pixelsHigh {
        for x in 0..<rep.pixelsWide {
          let p = pixel(rep, x, y)
          if p.a > 90 && p.r > 180 && p.g > 180 && p.b > 180 { n += 1 }
        }
      }
      return n
    }
    XCTAssertLessThan(whitePixels(near), whitePixels(far), "the specular tightens as the lens focuses")
    let implicit = try XCTUnwrap(SkinGlyph.render(look: look, state: "idle", phase: 0.25, size: 256))
    XCTAssertEqual(mid.tiffRepresentation, implicit.tiffRepresentation)
  }

  func testHalEyeLeansInAndRecedesWithProximity() throws {
    let look = SkinLook(skin: try XCTUnwrap(allSkins()["hal-9000"]))
    let side = 160
    let c = side / 2
    func render(_ focus: Double) throws -> NSBitmapImageRep {
      try XCTUnwrap(SkinGlyph.render(look: look, state: "listening", phase: 0.25, size: side, focus: focus))
    }
    func glassReach(_ rep: NSBitmapImageRep) -> Int {
      var g = 0
      for k in 0..<c where pixel(rep, c + k, c).a > 200 { g = k }
      return g
    }
    func pupilReach(_ rep: NSBitmapImageRep) -> Int {
      var k = 0
      while k < c, pixel(rep, c + k, c).r > 150, pixel(rep, c + k, c).a > 150 { k += 1 }
      return k - 1
    }
    let far = try render(0)
    let mid = try render(0.5)
    let near = try render(1)

    XCTAssertGreaterThan(glassReach(near), glassReach(far) + Int(0.08 * Double(c)), "the glass swells as he leans in")
    XCTAssertGreaterThan(glassReach(mid), glassReach(far), "halfway is between far and near")
    XCTAssertLessThan(glassReach(mid), glassReach(near))

    XCTAssertGreaterThan(pupilReach(near), pupilReach(far) + 8, "the pupil dilates as he leans in (0.08 r → 0.23 r)")
    XCTAssertGreaterThan(pupilReach(mid), pupilReach(far) + 3)
    XCTAssertLessThan(pupilReach(mid), pupilReach(near))

    XCTAssertGreaterThan(stats(near).redish, Int(Double(stats(far).redish) * 1.8), "the eye lights up as he leans in")
    XCTAssertGreaterThan(stats(mid).redish, stats(far).redish)
    XCTAssertGreaterThan(stats(near).redish, stats(mid).redish)
  }

  func testLevelControllerReadsTheFeedAndGoesStale() throws {
    let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("skysuit-level-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: tmp) }
    let dir = tmp.appendingPathComponent("data/audio")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let root = tmp
    try FileManager.default.createDirectory(at: root.appendingPathComponent("config"), withIntermediateDirectories: true)
    try #"{"identity":{"skin":"default"},"directories":{"data":"./data"}}"#.write(
      to: root.appendingPathComponent("config/skysuit.config.json"), atomically: true, encoding: .utf8
    )
    let file = dir.appendingPathComponent("level.json")
    let feed = AudioLevelFeed(at: ISO8601DateFormatter().string(from: Date()), level: 0.75, sourceId: "mic")
    try JSONEncoder().encode(feed).write(to: file)

    let levels = LevelController(root: root)
    levels.reload()
    XCTAssertEqual(levels.current(), 0.75, accuracy: 0.001)
    XCTAssertEqual(levels.current(maxAge: -1), 0, accuracy: 0.001)
  }

  func testB13IsAnOldCRTMonitorFace() throws {
    let manifest = try XCTUnwrap(allSkins()["b13"])
    let look = SkinLook(skin: manifest)
    XCTAssertEqual(SkinGlyph.family(look, state: "idle"), .crt)
    let rep = try XCTUnwrap(SkinGlyph.render(look: look, state: "idle", phase: 0.25, size: 128))
    var casing = 0, phosphor = 0, pink = 0
    for y in 0..<rep.pixelsHigh {
      for x in 0..<rep.pixelsWide {
        let p = pixel(rep, x, y)
        if p.a > 200 && p.r > 150 && p.r >= p.g && p.g > p.b && p.r - p.b < 60 { casing += 1 }
        if p.a > 60 && p.g > p.r + 15 && p.g > p.b + 3 { phosphor += 1 }
        if p.a > 60 && p.r > p.g + 60 && p.b > p.g + 40 { pink += 1 }
      }
    }
    XCTAssertGreaterThan(casing, 800, "a beige CRT casing is drawn")
    XCTAssertGreaterThan(phosphor, 500, "a green phosphor screen is drawn")
    XCTAssertGreaterThan(pink, 8, "the pink power LED on the chin is drawn")
    XCTAssertEqual(pixel(rep, 1, 1).a, 0)
  }

  func testB13TheScreenFollowsTheAudioLevelAndStatesDiffer() throws {
    let look = SkinLook(skin: try XCTUnwrap(allSkins()["b13"]))
    func green(_ rep: NSBitmapImageRep) -> Int {
      var n = 0
      for y in 0..<rep.pixelsHigh {
        for x in 0..<rep.pixelsWide {
          let p = pixel(rep, x, y)
          if p.a > 60 && p.g > p.r + 30 && p.g > p.b + 20 { n += 1 }
        }
      }
      return n
    }
    let quiet = try XCTUnwrap(SkinGlyph.render(look: look, state: "listening", level: 0, phase: 0.25, size: 128))
    let loud = try XCTUnwrap(SkinGlyph.render(look: look, state: "listening", level: 0.9, phase: 0.25, size: 128))
    XCTAssertGreaterThan(green(loud), green(quiet), "the waveform/eye glow grows with the audio level")
    let other = try XCTUnwrap(SkinGlyph.render(look: look, state: "listening", level: 0.9, phase: 0.7, size: 128))
    XCTAssertNotEqual(loud.tiffRepresentation, other.tiffRepresentation, "the phase animates the screen")
    let idle = try XCTUnwrap(SkinGlyph.render(look: look, state: "idle", phase: 0.25, size: 128))
    let thinking = try XCTUnwrap(SkinGlyph.render(look: look, state: "thinking", phase: 0.25, size: 128))
    let acting = try XCTUnwrap(SkinGlyph.render(look: look, state: "acting", phase: 0.25, size: 128))
    XCTAssertNotEqual(idle.tiffRepresentation, loud.tiffRepresentation)
    XCTAssertNotEqual(idle.tiffRepresentation, thinking.tiffRepresentation)
    XCTAssertNotEqual(thinking.tiffRepresentation, acting.tiffRepresentation)
    let small = try XCTUnwrap(SkinGlyph.render(look: look, state: "idle", size: 18))
    XCTAssertGreaterThan(stats(small).opaque, 60, "18 pt menu-bar icon carries the CRT face")
  }

  func testSparkSkinIsAVioletSparkFace() throws {
    let skin = SkinManifest(
      id: "spark-test", name: "Spark", version: "0.0.1", description: nil,
      palette: ["ink": "#efeaff", "ink-dim": "#9b93bf", "accent": "#9d7bff", "accent-soft": "#9d7bff33", "surface": "#0d0b1ae6", "danger": "#ff6b6b"],
      states: [
        "idle": SkinState(look: ["bar": "dot", "ink": "var:ink-dim"]),
        "listening": SkinState(look: ["wave": "bars", "bar": "wave", "ink": "var:accent"]),
        "thinking": SkinState(look: ["bar": "spinner", "ink": "var:accent"]),
        "acting": SkinState(look: ["bar": "reticle", "ink": "var:accent"]),
      ],
      actions: nil,
      behaviours: [SkinBehaviour(id: "spark-face", description: "test", params: ["spokes": .number(4), "glow": .number(0.55)])],
      voice: nil)
    let look = SkinLook(skin: skin)
    XCTAssertEqual(SkinGlyph.family(look, state: "idle"), .spark)
    let rep = try XCTUnwrap(SkinGlyph.render(look: look, state: "idle", phase: 0.25, size: 128))
    let s = stats(rep)
    XCTAssertGreaterThan(s.bluish, 1200, "the spark and ring are violet (#9d7bff)")
    XCTAssertEqual(s.redish, 0)
    XCTAssertEqual(s.cyan, 0)
    XCTAssertEqual(pixel(rep, 1, 1).a, 0, "the face is a circle, not a block")
    let quiet = try XCTUnwrap(SkinGlyph.render(look: look, state: "listening", level: 0, phase: 0.25, size: 128))
    let loud = try XCTUnwrap(SkinGlyph.render(look: look, state: "listening", level: 0.9, phase: 0.25, size: 128))
    XCTAssertGreaterThan(stats(loud).bluish, stats(quiet).bluish, "the spark grows with the level")
    let other = try XCTUnwrap(SkinGlyph.render(look: look, state: "listening", level: 0.9, phase: 0.6, size: 128))
    XCTAssertNotEqual(loud.tiffRepresentation, other.tiffRepresentation, "the phase turns the spark")
    let thinking = try XCTUnwrap(SkinGlyph.render(look: look, state: "thinking", phase: 0.25, size: 128))
    let acting = try XCTUnwrap(SkinGlyph.render(look: look, state: "acting", phase: 0.25, size: 128))
    XCTAssertNotEqual(rep.tiffRepresentation, loud.tiffRepresentation, "idle and listening differ")
    XCTAssertNotEqual(loud.tiffRepresentation, thinking.tiffRepresentation, "listening and thinking differ")
    XCTAssertNotEqual(thinking.tiffRepresentation, acting.tiffRepresentation, "thinking and acting differ")
    let small = try XCTUnwrap(SkinGlyph.render(look: look, state: "idle", size: 37))
    XCTAssertGreaterThan(stats(small).bluish, 40, "the agent avatar carries its own spark face")
  }

  func testHalOuterRingFitsInThePaddedLensPanel() throws {
    let look = SkinLook(skin: try XCTUnwrap(allSkins()["hal-9000"]))
    let d = Int(MuteBubblePanel.lensDiameter(notchWidth: 220))
    let pad = Int(MuteBubblePanel.lensPadding)
    let side = d + 2 * pad
    func render(in canvas: Int, inset: Int) throws -> NSBitmapImageRep {
      let rep = try XCTUnwrap(NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: canvas, pixelsHigh: canvas,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
      let gfx = try XCTUnwrap(NSGraphicsContext(bitmapImageRep: rep))
      NSGraphicsContext.saveGraphicsState()
      NSGraphicsContext.current = gfx
      let ctx = gfx.cgContext
      ctx.clear(CGRect(x: 0, y: 0, width: canvas, height: canvas))
      SkinGlyph.draw(
        in: ctx,
        rect: CGRect(x: inset, y: inset, width: canvas - 2 * inset, height: canvas - 2 * inset),
        look: look, state: "listening", level: 1, phase: 0.25
      )
      gfx.flushGraphics()
      NSGraphicsContext.restoreGraphicsState()
      return rep
    }
    let padded = try render(in: side, inset: pad)
    var borderOpaque = 0
    var inPadding = 0
    for y in 0..<side {
      for x in 0..<side {
        guard pixel(padded, x, y).a > 24 else { continue }
        let r = hypot(Double(x - side / 2) + 0.5, Double(y - side / 2) + 0.5)
        if r > Double(d) / 2 { inPadding += 1 }
        if x == 0 || y == 0 || x == side - 1 || y == side - 1 { borderOpaque += 1 }
      }
    }
    XCTAssertEqual(borderOpaque, 0, "the padded panel's edge stays clear")
    XCTAssertGreaterThan(inPadding, 0, "the ring uses the padding — the lens-sized panel clipped it")
    let old = try render(in: d, inset: 0)
    var oldEdge = 0
    for i in 0..<d {
      if pixel(old, i, 0).a > 24 || pixel(old, i, d - 1).a > 24 || pixel(old, 0, i).a > 24 || pixel(old, d - 1, i).a > 24 { oldEdge += 1 }
    }
    XCTAssertGreaterThan(oldEdge, 0, "the lens-sized panel clipped the ring (red-before)")
  }

  func testHalRingIsPronouncedWhenHeSpeaks() throws {
    let look = SkinLook(skin: try XCTUnwrap(allSkins()["hal-9000"]))
    let side = 160
    let pad = 16
    let c = side / 2
    func render(_ level: Double) throws -> NSBitmapImageRep {
      let rep = try XCTUnwrap(NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
      let gfx = try XCTUnwrap(NSGraphicsContext(bitmapImageRep: rep))
      NSGraphicsContext.saveGraphicsState()
      NSGraphicsContext.current = gfx
      let ctx = gfx.cgContext
      ctx.clear(CGRect(x: 0, y: 0, width: side, height: side))
      SkinGlyph.draw(
        in: ctx,
        rect: CGRect(x: pad, y: pad, width: side - 2 * pad, height: side - 2 * pad),
        look: look, state: "listening", level: level, phase: 0.25
      )
      gfx.flushGraphics()
      NSGraphicsContext.restoreGraphicsState()
      return rep
    }
    func reach(_ rep: NSBitmapImageRep) -> Int {
      var maxR = 0
      for dx in 0..<c {
        let p = pixel(rep, c + dx, c)
        if p.a > 60 && p.r > p.g + 20 && p.r > p.b + 20 { maxR = max(maxR, dx) }
      }
      return maxR
    }
    let silent = try render(0)
    let mid = try render(0.5)
    let loud = try render(0.9)
    XCTAssertGreaterThan(reach(mid), reach(silent) + 2, "a half-level voice already pushes the ring out")
    XCTAssertGreaterThan(reach(loud), reach(mid) + 1, "more voice, further out")
    XCTAssertGreaterThan(stats(loud).redish, stats(silent).redish + 1500, "the ring thickens + the glow lights with speech")
    XCTAssertGreaterThan(stats(mid).redish, stats(silent).redish + 800, "even a gentle voice lights it well")
  }

  func testHalRingSitsQuietOnTheRoomNoiseFloorAndJumpsWhenHeSpeaks() throws {
    XCTAssertEqual(SkinGlyph.speechEnvelope(0.30), 0, accuracy: 0.001, "the measured room floor (0.30) is NOT speech")
    XCTAssertEqual(SkinGlyph.speechEnvelope(0.40), 0, accuracy: 0.001)
    XCTAssertGreaterThan(SkinGlyph.speechEnvelope(0.70), 0.8, "a spoken syllable (0.55–0.80) reads strong")

    let look = SkinLook(skin: try XCTUnwrap(allSkins()["hal-9000"]))
    let side = 160
    let pad = 16
    let c = side / 2
    func render(_ level: Double) throws -> NSBitmapImageRep {
      let rep = try XCTUnwrap(NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
      let gfx = try XCTUnwrap(NSGraphicsContext(bitmapImageRep: rep))
      NSGraphicsContext.saveGraphicsState()
      NSGraphicsContext.current = gfx
      let ctx = gfx.cgContext
      ctx.clear(CGRect(x: 0, y: 0, width: side, height: side))
      SkinGlyph.draw(
        in: ctx,
        rect: CGRect(x: pad, y: pad, width: side - 2 * pad, height: side - 2 * pad),
        look: look, state: "listening", level: level, phase: 0.25
      )
      gfx.flushGraphics()
      NSGraphicsContext.restoreGraphicsState()
      return rep
    }
    func reach(_ rep: NSBitmapImageRep) -> Int {
      var maxR = 0
      for dx in 0..<c {
        let p = pixel(rep, c + dx, c)
        if p.a > 60 && p.r > p.g + 20 && p.r > p.b + 20 { maxR = max(maxR, dx) }
      }
      return maxR
    }
    let silent = try render(0)
    let floor = try render(0.30)
    let voice = try render(0.70)
    XCTAssertEqual(reach(floor), reach(silent), "the room floor draws the same ring as silence — not a speaking ring")
    XCTAssertEqual(stats(floor).redish, stats(silent).redish, "the room floor does not light the ring")
    XCTAssertGreaterThan(reach(voice), reach(floor) + 4, "his voice jumps the ring well out of the room floor")
    XCTAssertGreaterThan(stats(voice).redish, stats(floor).redish + 1200, "and lights it")
  }

  func testHalRingStaysARingWhenHeSpeaks() throws {
    let look = SkinLook(skin: try XCTUnwrap(allSkins()["hal-9000"]))
    let side = 160
    let pad = 16
    let c = side / 2
    let rep = try XCTUnwrap(NSBitmapImageRep(
      bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side,
      bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
      colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
    let gfx = try XCTUnwrap(NSGraphicsContext(bitmapImageRep: rep))
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = gfx
    let ctx = gfx.cgContext
    ctx.clear(CGRect(x: 0, y: 0, width: side, height: side))
    SkinGlyph.draw(
      in: ctx,
      rect: CGRect(x: pad, y: pad, width: side - 2 * pad, height: side - 2 * pad),
      look: look, state: "listening", level: 0.9, phase: 0.25
    )
    gfx.flushGraphics()
    NSGraphicsContext.restoreGraphicsState()
    func reaches() -> [Int] {
      var out: [Int] = []
      let n = 72
      for i in 0..<n {
        let a = Double(i) / Double(n) * 2 * .pi
        var outer = 0
        for k in 0..<c {
          let p = pixel(rep, c + Int((Double(k) * cos(a)).rounded()), c + Int((Double(k) * sin(a)).rounded()))
          if p.a > 200 && p.r > p.g + 20 && p.r > p.b + 20 { outer = k }
        }
        out.append(outer)
      }
      return out
    }
    let ring = reaches()
    let r = Double(c - pad)
    let mean = Double(ring.reduce(0, +)) / Double(ring.count)
    let lo = Double(try XCTUnwrap(ring.min()))
    let hi = Double(try XCTUnwrap(ring.max()))
    XCTAssertGreaterThan(lo, 0, "the ring is drawn in every direction")
    XCTAssertEqual(mean, 1.00 * r, accuracy: 0.06 * r, "the speaking ring is centred on its circle")
    XCTAssertEqual(hi - mean, mean - lo, accuracy: 0.06 * r, "the ripple is balanced around the ring")
    XCTAssertLessThanOrEqual(hi - lo, 0.42 * r, "the ripple is bounded around the ring")
  }

  func testHalRingWaveIsPronouncedWhenHeSpeaks() throws {
    let look = SkinLook(skin: try XCTUnwrap(allSkins()["hal-9000"]))
    let side = 160
    let pad = 16
    let c = side / 2
    func reaches(_ level: Double, _ phase: Double) throws -> [Int] {
      let rep = try XCTUnwrap(NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
      let gfx = try XCTUnwrap(NSGraphicsContext(bitmapImageRep: rep))
      NSGraphicsContext.saveGraphicsState()
      NSGraphicsContext.current = gfx
      let ctx = gfx.cgContext
      ctx.clear(CGRect(x: 0, y: 0, width: side, height: side))
      SkinGlyph.draw(
        in: ctx,
        rect: CGRect(x: pad, y: pad, width: side - 2 * pad, height: side - 2 * pad),
        look: look, state: "listening", level: level, phase: phase
      )
      gfx.flushGraphics()
      NSGraphicsContext.restoreGraphicsState()
      let n = 72
      var out: [Int] = []
      for i in 0..<n {
        let a = Double(i) / Double(n) * 2 * .pi
        var outer = 0
        for k in 0..<c {
          let p = pixel(rep, c + Int((Double(k) * cos(a)).rounded()), c + Int((Double(k) * sin(a)).rounded()))
          if p.a > 200 && p.r > p.g + 20 && p.r > p.b + 20 { outer = k }
        }
        out.append(outer)
      }
      return out
    }
    func swing(_ r: [Int]) -> Double { Double((r.max() ?? 0) - (r.min() ?? 0)) }
    let r = Double(c - pad)
    let loud = try reaches(0.9, 0.25)
    let gentle = try reaches(0.6, 0.25)
    XCTAssertGreaterThanOrEqual(swing(loud), 0.28 * r, "a spoken syllable swings the ring band by a quarter of the lens radius — pronounced, not a hint")
    XCTAssertGreaterThanOrEqual(swing(gentle), 0.15 * r, "even a gentler syllable shows a clear wave")
  }

  func testHalRingIsAFineLine() throws {
    let look = SkinLook(skin: try XCTUnwrap(allSkins()["hal-9000"]))
    let side = 160
    let pad = 16
    let c = side / 2
    let rep = try XCTUnwrap(NSBitmapImageRep(
      bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side,
      bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
      colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
    let gfx = try XCTUnwrap(NSGraphicsContext(bitmapImageRep: rep))
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = gfx
    let ctx = gfx.cgContext
    ctx.clear(CGRect(x: 0, y: 0, width: side, height: side))
    SkinGlyph.draw(
      in: ctx,
      rect: CGRect(x: pad, y: pad, width: side - 2 * pad, height: side - 2 * pad),
      look: look, state: "listening", level: 0, phase: 0.25
    )
    gfx.flushGraphics()
    NSGraphicsContext.restoreGraphicsState()
    let r = Double(c - pad)
    var widths: [Int] = []
    for i in 0..<8 {
      let a = Double(i) / 8.0 * 2 * .pi
      var thick = 0
      for k in Int(0.82 * r)..<Int(1.02 * r) {
        let p = pixel(rep, c + Int((Double(k) * cos(a)).rounded()), c + Int((Double(k) * sin(a)).rounded()))
        if p.a > 100 && p.r > p.g + 20 && p.r > p.b + 20 { thick += 1 }
      }
      widths.append(thick)
    }
    let mean = Double(widths.reduce(0, +)) / Double(widths.count)
    XCTAssertGreaterThan(mean, 0, "the ring is drawn")
    XCTAssertLessThanOrEqual(mean, 4, "the ring is a FINE line — ~2 px on the 64 px lens (build 62 was ~5 px)")
    XCTAssertLessThan(r * 0.04, 3.0, "the base band is r·0.04 — a fine line, not a slab")
  }

  func testHalRingWavesAsAWaveformWhenHeSpeaks() throws {
    let look = SkinLook(skin: try XCTUnwrap(allSkins()["hal-9000"]))
    let side = 160
    let pad = 16
    let c = side / 2
    func reaches(_ level: Double, _ phase: Double, minAlpha: Int = 200) throws -> [Int] {
      let rep = try XCTUnwrap(NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
      let gfx = try XCTUnwrap(NSGraphicsContext(bitmapImageRep: rep))
      NSGraphicsContext.saveGraphicsState()
      NSGraphicsContext.current = gfx
      let ctx = gfx.cgContext
      ctx.clear(CGRect(x: 0, y: 0, width: side, height: side))
      SkinGlyph.draw(
        in: ctx,
        rect: CGRect(x: pad, y: pad, width: side - 2 * pad, height: side - 2 * pad),
        look: look, state: "listening", level: level, phase: phase
      )
      gfx.flushGraphics()
      NSGraphicsContext.restoreGraphicsState()
      let n = 72
      var out: [Int] = []
      for i in 0..<n {
        let a = Double(i) / Double(n) * 2 * .pi
        var outer = 0
        for k in 0..<c {
          let p = pixel(rep, c + Int((Double(k) * cos(a)).rounded()), c + Int((Double(k) * sin(a)).rounded()))
          if p.a > minAlpha && p.r > p.g + 20 && p.r > p.b + 20 { outer = k }
        }
        out.append(outer)
      }
      return out
    }
    func lobes(_ r: [Int]) -> Int {
      var n = 0
      let count = r.count
      for i in 0..<count {
        let prev = r[(i + count - 1) % count]
        let next = r[(i + 1) % count]
        if r[i] > prev && r[i] >= next { n += 1 }
      }
      return n
    }
    let silent = try reaches(0, 0.25, minAlpha: 100)
    let loud = try reaches(0.9, 0.25)
    let later = try reaches(0.9, 0.6)
    let silentSpread = (silent.max() ?? 0) - (silent.min() ?? 0)
    let loudSpread = (loud.max() ?? 0) - (loud.min() ?? 0)
    XCTAssertLessThanOrEqual(silentSpread, 2, "silent, the ring is a plain circle")
    XCTAssertGreaterThanOrEqual(loudSpread, 2, "while he speaks the ring band waves — its radius varies around the circle")
    XCTAssertGreaterThanOrEqual(lobes(loud), 8, "a multi-lobe waveform, not a fixed 3-lobe triangle")
    XCTAssertGreaterThanOrEqual(lobes(later), 8, "multi-lobe at every phase")
    XCTAssertGreaterThanOrEqual((later.max() ?? 0) - (later.min() ?? 0), 2, "still a pronounced wave at the other phase")
    let diffs = zip(loud, later).map { abs($0 - $1) }
    let meanDiff = Double(diffs.reduce(0, +)) / Double(diffs.count)
    XCTAssertGreaterThanOrEqual(meanDiff, 1.5, "the waveform reshapes with the animation phase — not one frozen wave")
    XCTAssertGreaterThanOrEqual(diffs.max() ?? 0, 4, "the reshaping is visible, not a hint")
    func mean(_ v: [Int]) -> Double { Double(v.reduce(0, +)) / Double(v.count) }
    func corr(_ x: [Int], _ y: [Int]) -> Double {
      let mx = mean(x), my = mean(y)
      var num = 0.0, dx = 0.0, dy = 0.0
      for (a, b) in zip(x, y) {
        num += (Double(a) - mx) * (Double(b) - my)
        dx += (Double(a) - mx) * (Double(a) - mx)
        dy += (Double(b) - my) * (Double(b) - my)
      }
      return num / max(0.000_1, sqrt(dx * dy))
    }
    XCTAssertLessThan(corr(loud, later), 0.6, "the crests move — the wave is free to change, not crest-locked")
    XCTAssertNotEqual(loud, later, "the shape changes with the phase")
  }

  func testHalRingAnswersHisVoiceWithBrightnessNotBoldness() throws {
    let look = SkinLook(skin: try XCTUnwrap(allSkins()["hal-9000"]))
    let side = 160
    let pad = 16
    let c = side / 2
    let r = Double(c - pad)
    func render(_ level: Double, _ state: String) throws -> NSBitmapImageRep {
      let rep = try XCTUnwrap(NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
      let gfx = try XCTUnwrap(NSGraphicsContext(bitmapImageRep: rep))
      NSGraphicsContext.saveGraphicsState()
      NSGraphicsContext.current = gfx
      let ctx = gfx.cgContext
      ctx.clear(CGRect(x: 0, y: 0, width: side, height: side))
      SkinGlyph.draw(
        in: ctx,
        rect: CGRect(x: pad, y: pad, width: side - 2 * pad, height: side - 2 * pad),
        look: look, state: state, level: level, phase: 0.25
      )
      gfx.flushGraphics()
      NSGraphicsContext.restoreGraphicsState()
      return rep
    }
    func ringLight(_ rep: NSBitmapImageRep) -> (full: Int, green: Double, peak: Int) {
      var full = 0, peak = 0
      var gSum = 0.0
      for y in 0..<side {
        for x in 0..<side {
          let d = hypot(Double(x) + 0.5 - Double(c), Double(y) + 0.5 - Double(c)) / r
          guard d >= 0.78, d <= 1.25 else { continue }
          let p = pixel(rep, x, y)
          guard p.a > 60, p.r > p.g + 20, p.r > p.b + 20 else { continue }
          peak = max(peak, p.a)
          if p.a >= 200 { full += 1; gSum += Double(p.g) }
        }
      }
      return (full, full > 0 ? gSum / Double(full) : 0, peak)
    }
    let silent = ringLight(try render(0, "listening"))
    let loud = ringLight(try render(0.9, "listening"))
    XCTAssertLessThanOrEqual(silent.peak, 140, "resting, the ring is dim — its own light has room to rise")
    XCTAssertEqual(silent.full, 0, "the resting ring is not at full brightness")
    XCTAssertGreaterThanOrEqual(loud.peak, 245, "his voice lifts the ring to full brightness")
    XCTAssertGreaterThan(loud.full, 400, "a spoken syllable lights the ring band at full alpha")
    XCTAssertGreaterThanOrEqual(loud.green, 70, "the speaking ring burns white-hot — brighter in luminance, not only redder (accent green is 43)")
    XCTAssertGreaterThanOrEqual(ringLight(try render(0.9, "thinking")).peak, 245, "the voice brightens the ring while the agent is thinking too")
    func crestThickness(_ rep: NSBitmapImageRep) -> Int {
      var crests: [(Int, Double)] = []
      for i in 0..<72 {
        let a = Double(i) / 72 * 2 * .pi
        for k in stride(from: Int(1.25 * r), to: 10, by: -1) {
          let p = pixel(rep, c + Int((Double(k) * cos(a)).rounded()), c + Int((Double(k) * sin(a)).rounded()))
          if p.a >= 200 && p.r > p.g + 20 && p.r > p.b + 20 { crests.append((i, Double(k))); break }
        }
      }
      var worst = 0
      for (i, _) in crests.sorted(by: { $0.1 > $1.1 }).prefix(8) {
        let a = Double(i) / 72 * 2 * .pi
        var run = 0
        for k in stride(from: Int(1.25 * r), to: 10, by: -1) {
          let p = pixel(rep, c + Int((Double(k) * cos(a)).rounded()), c + Int((Double(k) * sin(a)).rounded()))
          if p.a >= 190 && p.r > p.g + 20 && p.r > p.b + 20 { run += 1 } else if run > 0 { break }
        }
        worst = max(worst, run)
      }
      return worst
    }
    XCTAssertLessThanOrEqual(crestThickness(try render(0.9, "listening")), 5, "the speaking band stays a fine line — brightness, not boldness")
  }

  func testHalLensFlareGrowsWithTheCameraDistance() throws {
    let look = SkinLook(skin: try XCTUnwrap(allSkins()["hal-9000"]))
    let side = 160
    let c = side / 2
    let r = Double(c)
    func render(_ focus: Double) throws -> NSBitmapImageRep {
      try XCTUnwrap(SkinGlyph.render(look: look, state: "idle", phase: 0.25, size: side, focus: focus))
    }
    let d = 0.45 * r
    let px = Int(Double(c) + 0.8525 * d)
    let py = Int(Double(c) + 0.5227 * d)
    func flareLum(_ rep: NSBitmapImageRep) -> Int {
      let p = pixel(rep, px, py)
      return p.r + p.g + p.b
    }
    let far = try render(0)
    let mid = try render(0.5)
    let near = try render(1)
    XCTAssertGreaterThan(flareLum(mid), flareLum(far) + 20, "the flare grows as he leans in")
    XCTAssertGreaterThan(flareLum(near), flareLum(mid), "near is the brightest flare")
    XCTAssertGreaterThan(stats(near).redish, stats(far).redish)
  }

  func testTeLcdDrawsTheExampleArtworkPerState() throws {
    try assertTeFaceArtwork(skin: "te-lcd", aspect: 873.0 / 348.0)
  }

  func testTePaperDrawsTheExampleArtworkPerState() throws {
    try assertTeFaceArtwork(skin: "te-paper", aspect: 870.0 / 366.0)
  }

  private func assertTeFaceArtwork(skin id: String, aspect expected: Double) throws {
    let skin = try XCTUnwrap(allSkins()[id])
    let look = SkinLook(skin: skin)
    XCTAssertEqual(SkinGlyph.family(look, state: "idle"), .faceArtwork, "the shipped skin draws its own artwork")
    let face = try XCTUnwrap(look.face)
    XCTAssertTrue(face.image.hasSuffix("skins/\(id)/face-idle.png"), face.image)
    XCTAssertTrue(FileManager.default.fileExists(atPath: face.image), "the idle artwork is on disk")
    let aspect = try XCTUnwrap(SkinGlyph.faceAspect(face.image))
    XCTAssertEqual(aspect, expected, accuracy: 0.05, "the cutout is the example device (wide-short)")
    for state in ["listening", "thinking", "acting"] {
      let p = try XCTUnwrap(face.states?[state], "\(state) artwork path")
      XCTAssertTrue(p.hasSuffix("skins/\(id)/face-\(state).png"), p)
      XCTAssertTrue(FileManager.default.fileExists(atPath: p), "\(state) artwork on disk")
    }
    let screen = try XCTUnwrap(NSScreen.main ?? NSScreen.screens.first)
    let w = MuteBubblePanel.slotWidth(for: look, screen: screen)
    let h = MuteBubblePanel.slotHeight(for: look, screen: screen)
    XCTAssertEqual(h, (w / aspect).rounded(), accuracy: 1.0, "the slot is as tall as the artwork's aspect")
    XCTAssertLessThan(h, w, "a wide, short slot — not a square")
    var renders: [NSBitmapImageRep] = []
    for state in ["idle", "listening", "thinking", "acting"] {
      let r = try XCTUnwrap(SkinGlyph.render(look: look, state: state, phase: 0.25, size: 256))
      XCTAssertGreaterThan(stats(r).opaque, 15000, "\(state): the device artwork is drawn")
      renders.append(r)
    }
    for i in 0..<renders.count {
      for j in (i + 1)..<renders.count {
        XCTAssertNotEqual(renders[i].tiffRepresentation, renders[j].tiffRepresentation,
                          "states \(i) and \(j) draw different example devices")
      }
    }
  }

  func testTeSkinsWithoutArtworkFallBackToTheDrawnDevice() throws {
    for (id, family) in [("te-lcd", SkinGlyph.Family.teLcd), ("te-paper", SkinGlyph.Family.tePaper)] {
      let shipped = try XCTUnwrap(allSkins()[id])
      let drawn = SkinManifest(
        id: shipped.id, name: shipped.name, version: shipped.version, description: shipped.description,
        palette: shipped.palette, states: shipped.states, actions: shipped.actions,
        behaviours: shipped.behaviours, voice: shipped.voice, slot: shipped.slot, face: nil)
      let look = SkinLook(skin: drawn)
      XCTAssertEqual(SkinGlyph.family(look, state: "idle"), family, "\(id): drawn fallback")
      let idle = try XCTUnwrap(SkinGlyph.render(look: look, state: "idle", phase: 0.25, size: 128))
      XCTAssertGreaterThan(stats(idle).opaque, 4000, "\(id): the drawn device renders")
    }
  }

  func testWheatleySkinSpinsOnItsAxisBobsAndDrawsABlueEye() throws {
    let look = SkinLook(skin: try XCTUnwrap(allSkins()["wheatley"]))
    XCTAssertEqual(SkinGlyph.family(look, state: "idle"), .wheatley, "behaviour wheatley-orb selects the family")

    // Front (phase 0): a light shell with a big blue iris in the middle of it.
    let front = try XCTUnwrap(SkinGlyph.render(look: look, state: "idle", phase: 0, size: 256))
    let frontStats = stats(front)
    XCTAssertGreaterThan(frontStats.opaque, 25_000, "the sphere fills the slot")
    XCTAssertGreaterThan(frontStats.bluish, 1_500, "the blue eye faces the viewer at phase 0")
    let centre = pixel(front, 128, 128)
    XCTAssertLessThan(centre.r + centre.g + centre.b, 80, "the pupil sits at the centre")

    // Back (phase 0.5): the shell has turned half a revolution — the eye has gone round the back.
    let back = try XCTUnwrap(SkinGlyph.render(look: look, state: "idle", phase: 0.5, size: 256))
    XCTAssertLessThan(stats(back).bluish * 4, frontStats.bluish, "the eye turns away behind the shell")
    XCTAssertGreaterThan(stats(back).opaque, 25_000, "the shell is still there")

    // The spin: an eighth of a turn moves the eye toward the limb and the seams with it.
    let quarter = try XCTUnwrap(SkinGlyph.render(look: look, state: "idle", phase: 0.125, size: 256))
    XCTAssertNotEqual(front.tiffRepresentation, quarter.tiffRepresentation, "phase moves the face")
    XCTAssertNotEqual(front.tiffRepresentation, back.tiffRepresentation)

    // The bob: the body floats up at phase 0.25 and down at phase 0.75.
    func topRow(_ rep: NSBitmapImageRep) -> Int {
      for y in 0..<rep.pixelsHigh {
        for x in 0..<rep.pixelsWide where pixel(rep, x, y).a > 30 { return y }
      }
      return rep.pixelsHigh
    }
    let high = try XCTUnwrap(SkinGlyph.render(look: look, state: "idle", phase: 0.25, size: 256))
    let low = try XCTUnwrap(SkinGlyph.render(look: look, state: "idle", phase: 0.75, size: 256))
    XCTAssertGreaterThanOrEqual(abs(topRow(high) - topRow(low)), 6, "the body bobs up and down")

    // Four states: each draws its own face (lid, gaze/level, thinking spinner, acting reticle).
    var renders: [NSBitmapImageRep] = []
    for state in ["idle", "listening", "thinking", "acting"] {
      let r = try XCTUnwrap(SkinGlyph.render(look: look, state: state, level: 0.8, phase: 0, size: 256))
      XCTAssertGreaterThan(stats(r).opaque, 25_000, "\(state): the sphere renders")
      renders.append(r)
    }
    for i in 0..<renders.count {
      for j in (i + 1)..<renders.count {
        XCTAssertNotEqual(renders[i].tiffRepresentation, renders[j].tiffRepresentation,
                          "states \(i) and \(j) draw different faces")
      }
    }
    let loud = try XCTUnwrap(SkinGlyph.render(look: look, state: "listening", level: 0.9, phase: 0, size: 256))
    let quiet = try XCTUnwrap(SkinGlyph.render(look: look, state: "listening", level: 0.1, phase: 0, size: 256))
    XCTAssertGreaterThan(stats(loud).bluish, stats(quiet).bluish, "the eye brightens with the voice")
  }
}
