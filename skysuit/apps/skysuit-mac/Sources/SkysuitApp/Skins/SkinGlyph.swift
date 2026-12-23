import AppKit
import ImageIO

enum SkinGlyph {
  enum Family { case lens, ringDot, reticle, crt, spark, cylon, notchPod, notchDrop, notchWings, teLcd, tePaper, wheatley, faceArtwork, generic }

  static let defaultFocus: Double = 0.5

  static let speechFloor: CGFloat = 0.42
  static let speechCeiling: CGFloat = 0.78

  static func speechEnvelope(_ level: CGFloat) -> CGFloat {
    let lvl = max(0, min(1, level))
    let lin = max(0, min(1, (lvl - speechFloor) / (speechCeiling - speechFloor)))
    return sqrt(lin)
  }

  static func family(_ look: SkinLook, state: String) -> Family {
    if let face = look.face, faceImage(face.image) != nil { return .faceArtwork }
    if look.behaviour("crt-face") != nil { return .crt }
    if look.behaviour("spark-face") != nil { return .spark }
    if look.behaviour("cylon-eye") != nil { return .cylon }
    if look.behaviour("notch-pod") != nil { return .notchPod }
    if look.behaviour("notch-face") != nil { return .notchDrop }
    if look.behaviour("notch-wings") != nil { return .notchWings }
    if look.behaviour("te-lcd") != nil { return .teLcd }
    if look.behaviour("te-paper") != nil { return .tePaper }
    if look.behaviour("wheatley-orb") != nil { return .wheatley }
    if look.behaviour("lens-glow") != nil { return .lens }
    if look.behaviour("ring-dot") != nil { return .ringDot }
    if look.behaviour("reticle") != nil { return .reticle }
    if look.lookValue("bar", in: state) == "lens" { return .lens }
    return .generic
  }

  static func draw(
    in ctx: CGContext,
    rect: CGRect,
    look: SkinLook,
    state: String,
    level: Double = 0,
    phase: Double = 0,
    focus: Double = defaultFocus,
    muted: Bool = false,
    notch: NotchGeometry? = nil,
    morph: Double? = nil,
    hoverU: CGFloat? = nil,
    topCorner: CGFloat = 0
  ) {
    let side = min(rect.width, rect.height)
    guard side > 0 else { return }
    let c = CGPoint(x: rect.midX, y: rect.midY)
    let r = side / 2
    let lvl = CGFloat(max(0, min(1, level)))
    let ph = CGFloat(phase)
    let fc = CGFloat(max(0, min(1, focus)))
    let fam = family(look, state: state)
    let isNotchSkin = fam == .notchPod || fam == .notchDrop || fam == .notchWings
      || (fam == .faceArtwork && isNotchBehaviour(look))
    if isNotchSkin, let notch { drawNotchCover(ctx, notch: notch, r: r, top: rect.maxY) }
    switch fam {
    case .lens: drawLens(ctx, c: c, r: r, look: look, state: state, level: lvl, phase: ph, focus: fc, muted: muted)
    case .ringDot: drawRingDot(ctx, c: c, r: r, look: look, state: state, level: lvl, phase: ph)
    case .reticle: drawReticle(ctx, c: c, r: r, look: look, state: state, level: lvl, phase: ph)
    case .crt: drawCRT(ctx, c: c, r: r, look: look, state: state, level: lvl, phase: ph)
    case .spark: drawSpark(ctx, c: c, r: r, look: look, state: state, level: lvl, phase: ph)
    case .cylon: drawCylon(ctx, c: c, r: r, look: look, state: state, level: lvl, phase: ph)
    case .notchPod: drawNotchPod(ctx, c: c, r: r, look: look, state: state, level: lvl, phase: ph, notch: notch)
    case .notchDrop: drawNotchDrop(ctx, c: c, r: r, look: look, state: state, level: lvl, phase: ph, notch: notch)
    case .notchWings: drawNotchWings(ctx, c: c, r: r, look: look, state: state, level: lvl, phase: ph, notch: notch)
    case .teLcd: drawTeLcd(ctx, c: c, r: r, look: look, state: state, level: lvl, phase: ph)
    case .tePaper: drawTePaper(ctx, c: c, r: r, look: look, state: state, level: lvl, phase: ph)
    case .wheatley: drawWheatley(ctx, c: c, r: r, look: look, state: state, level: lvl, phase: ph)
    case .faceArtwork: drawFaceArtwork(ctx, rect: rect, look: look, state: state, level: lvl, phase: ph, muted: muted, morph: morph, hoverU: hoverU, topCorner: topCorner)
    case .generic: drawGeneric(ctx, c: c, r: r, look: look, state: state, level: lvl, phase: ph, focus: fc)
    }
    if isNotchSkin, let notch {
      ctx.setFillColor(SkinGlyph.pitchBlack.cgColor)
      ctx.fill(notch.rect)
    }
  }

  static func isNotchBehaviour(_ look: SkinLook) -> Bool {
    look.behaviour("notch-wings") != nil || look.behaviour("notch-face") != nil || look.behaviour("notch-pod") != nil
  }

  static var faceCache: [String: CGImage] = [:]

  static func faceImage(_ path: String) -> CGImage? {
    let mtime = (try? FileManager.default.attributesOfItem(atPath: path)[.modificationDate] as? Date)?
      .timeIntervalSince1970 ?? 0
    let key = "\(path)|\(mtime)"
    if let hit = faceCache[key] { return hit }
    guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
          let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
    faceCache = [key: img]
    return img
  }

  static func faceAspect(_ path: String) -> CGFloat? {
    guard let img = faceImage(path), img.height > 0 else { return nil }
    return CGFloat(img.width) / CGFloat(img.height)
  }

  static func drawFaceArtwork(
    _ ctx: CGContext, rect: CGRect, look: SkinLook, state: String, level lvl: CGFloat, phase ph: CGFloat,
    muted: Bool = false, morph: Double? = nil, hoverU: CGFloat? = nil, topCorner: CGFloat = 0
  ) {
    if let restPath = look.face?.idle, let rest = faceImage(restPath),
       let awakePath = look.face?.image, let awake = faceImage(awakePath), awake.height > 0 {
      drawLiquidFaceArtwork(ctx, rect: rect, look: look, awake: awake, resting: rest,
                            state: state, lvl: lvl, ph: ph, muted: muted, morph: morph, hoverU: hoverU,
                            topCorner: topCorner)
      return
    }
    let face = look.face
    let path = face?.states?[state] ?? (state == "idle" ? (face?.idle ?? face?.image) : face?.image) ?? ""
    guard let img = faceImage(path), img.height > 0 else { return }
    let aspect = CGFloat(img.width) / CGFloat(img.height)
    let w = rect.width
    let h = min(rect.height, w / aspect)
    let r = CGRect(x: rect.minX, y: rect.maxY - h, width: w, height: h)
    ctx.saveGState()
    ctx.interpolationQuality = .high
    ctx.draw(img, in: r)
    ctx.restoreGState()

    guard look.behaviour("notch-wings") != nil else { return }
    let accent = look.accent
    let glowColor = paletteColor(look, "glow", accent)
    let core = paletteColor(look, "core", NSColor(srgbRed: 0.90, green: 0.98, blue: 1.0, alpha: 1))
    let glowParam = CGFloat(look.behaviourParam("notch-wings", "glow") ?? 0.7)
    let flicker = 0.5 + 0.5 * sin(ph * 2 * .pi)
    let speech: CGFloat = state == "listening" ? SkinGlyph.speechEnvelope(lvl) : 0

    let lit: CGFloat
    switch state {
    case "listening": lit = 0.60 + 0.40 * speech
    case "acting": lit = 1.0
    case "thinking": lit = 0.55 + 0.15 * flicker
    default: lit = 0.18 + 0.05 * flicker
    }

    func point(_ u: CGFloat, _ v: CGFloat) -> CGPoint {
      CGPoint(x: r.minX + u * r.width, y: r.maxY - v * r.height)
    }

    ctx.saveGState()
    ctx.clip(to: r, mask: img)
    ctx.setBlendMode(.plusLighter)

    let eyeLit = state == "idle" ? 0 : min(1, lit * (0.9 + 0.5 * glowParam))
    for u: CGFloat in [0.472, 0.528] {
      let c = point(u, 0.716)
      radialGlow(ctx, c: c, r: r.height * 0.12, color: core, alpha: 0.30 * eyeLit)
      radialGlow(ctx, c: c, r: r.height * 0.26, color: glowColor, alpha: 0.45 * eyeLit)
    }

    radialGlow(ctx, c: point(0.5, 0.273), r: r.height * 0.14, color: glowColor, alpha: state == "idle" ? 0 : 0.10 + 0.10 * lit)

    for u: CGFloat in [0.30, 0.70] {
      radialGlow(ctx, c: point(u, 0.46), r: r.height * 0.40, color: glowColor, alpha: (state == "idle" ? 0.02 : 0.12 + 0.22 * lit) * (0.5 + 0.6 * glowParam))
    }

    if state == "thinking" {
      let sweep = point(ph, 0.38)
      radialGlow(ctx, c: sweep, r: r.height * 0.75, color: core, alpha: 0.40 * (0.7 + 0.3 * flicker))
    }

    if state == "acting" {
      for u: CGFloat in [0.30, 0.70] {
        radialGlow(ctx, c: point(u, 0.42), r: r.height * 0.46, color: accent, alpha: 0.30 * glowParam)
      }
    }
    ctx.restoreGState()
  }

  static let liquidRows = 64
  static var liquidProfileCache: [String: [CGFloat]] = [:]

  static func liquidProfile(_ img: CGImage, path: String) -> [CGFloat] {
    let mtime = (try? FileManager.default.attributesOfItem(atPath: path)[.modificationDate] as? Date)?
      .timeIntervalSince1970 ?? 0
    let key = "\(path)|\(mtime)"
    if let hit = liquidProfileCache[key] { return hit }
    let rows = liquidRows, cols = 96
    var buf = [UInt8](repeating: 0, count: cols * rows * 4)
    var prof = [CGFloat](repeating: 0, count: rows)
    if let c = CGContext(
      data: &buf, width: cols, height: rows, bitsPerComponent: 8, bytesPerRow: cols * 4,
      space: CGColorSpaceCreateDeviceRGB(),
      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) {
      c.interpolationQuality = .low
      c.draw(img, in: CGRect(x: 0, y: 0, width: cols, height: rows))
      var raw = [CGFloat](repeating: 0, count: rows)
      for row in 0..<rows {
        var lo = cols, hi = -1
        for x in 0..<cols where buf[(row * cols + x) * 4 + 3] > 96 {
          if x < lo { lo = x }
          if x > hi { hi = x }
        }
        raw[row] = hi >= lo ? CGFloat(hi - lo + 1) / CGFloat(cols) : 0
      }
      prof = raw
      for _ in 0..<2 {
        var sm = raw
        for i in 1..<(rows - 1) { sm[i] = 0.25 * raw[i - 1] + 0.5 * raw[i] + 0.25 * raw[i + 1] }
        raw = sm
        prof = sm
      }
    }
    liquidProfileCache = [key: prof]
    return prof
  }

  static func drawLiquidFaceArtwork(
    _ ctx: CGContext, rect: CGRect, look: SkinLook, awake: CGImage, resting: CGImage,
    state: String, lvl: CGFloat, ph: CGFloat, muted: Bool = false, morph: Double?,
    hoverU: CGFloat? = nil, topCorner: CGFloat = 0
  ) {
    let m = look.face?.expand == false
      ? 0
      : CGFloat(max(0, min(1, morph ?? (state == "idle" ? 0 : 1))))
    let w = rect.width
    let hA = w * CGFloat(awake.height) / CGFloat(awake.width)
    let rA = CGRect(x: rect.minX, y: rect.maxY - hA, width: w, height: hA)
    let slotSpan = CGFloat(look.slot?.span ?? 1)
    let notchW = w / slotSpan
    let wR = look.face?.idleSpan.map { notchW * CGFloat($0) }
      ?? (w * CGFloat(resting.width) / CGFloat(awake.width))
    let hR = wR * CGFloat(resting.height) / CGFloat(resting.width)
    let rR = CGRect(x: rect.midX - wR / 2, y: rect.maxY - hR, width: wR, height: hR)

    if m <= 0.004 {
      // detached from the notch, the resting drop's TOP corners round like its
      // bottom ones — a spring value (topCorner 0 attached … >1 overshoot) so
      // detaching and re-attaching is elastic 
      ctx.saveGState()
      if topCorner > 0.001 {
        let rad = min(rR.width * 0.077, rR.height * 0.349) * CGFloat(topCorner)
        ctx.addPath(roundedTopPath(rR, radius: rad))
        ctx.clip()
      }
      ctx.saveGState()
      ctx.interpolationQuality = .high
      ctx.draw(resting, in: rR)
      ctx.restoreGState()
      let speech = SkinGlyph.speechEnvelope(lvl)
      if speech > 0.02 { drawNotchDropRimOff(ctx, rect: rR, mask: resting) }
      if muted && speech <= 0.02 { drawNotchDropRimDim(ctx, rect: rR, mask: resting) }
      drawNotchDropGlow(ctx, rect: rR, mask: resting, look: look, state: state, lvl: lvl, ph: ph, compact: true, muted: muted, hoverU: hoverU)
      drawNotchDropPickup(ctx, rect: rR, look: look, compact: true,
                          speech: speech, ph: ph)
      ctx.restoreGState()
      return
    }
    let restAlpha = max(0, 1 - m / 0.20)
    if restAlpha > 0.01 {
      ctx.saveGState()
      ctx.interpolationQuality = .high
      ctx.setAlpha(restAlpha)
      ctx.draw(resting, in: rR)
      ctx.restoreGState()
    }
    if m >= 0.996 {
      ctx.saveGState()
      ctx.interpolationQuality = .high
      ctx.draw(awake, in: rA)
      ctx.restoreGState()
      drawNotchDropGlow(ctx, rect: rA, mask: awake, look: look, state: state, lvl: lvl, ph: ph, compact: false, muted: muted)
      return
    }

    let prof = liquidProfile(awake, path: look.face?.image ?? "")
    let front = max(1, m * hA)
    let cap = min(front, hA * 0.30)
    let grow = 0.52 + 0.48 * (1 - (1 - m) * (1 - m))
    let wob = (1 - m) * (1 - m)
    let s = max(0, min(1, (m - 0.62) / 0.36))
    let silBlend = s * s * (3 - 2 * s)
    let bulbR = 0.45 * front
    let bulbC = front - bulbR
    let neckHalf = 0.22 * w * (0.34 + 0.66 * m)
    let notchHalf = notchW * 0.5
    let steps = 96
    var halves = [CGFloat](repeating: 0, count: steps + 1)
    for i in 0...steps {
      let t = CGFloat(i) / CGFloat(steps)
      let d = t * front
      let rf = (d / hA) * CGFloat(liquidRows - 1)
      let r0 = max(0, min(liquidRows - 2, Int(rf)))
      let fr = max(0, min(1, rf - CGFloat(r0)))
      let pv = prof[r0] * (1 - fr) + prof[r0 + 1] * fr
      var artHalf = pv * w * 0.5 * grow
      if d > front - cap {
        let u = (d - (front - cap)) / cap
        artHalf *= sqrt(max(0, 1 - u * u))
      }
      let cd = d - bulbC
      var dropHalf: CGFloat = 0
      if d <= bulbC {
        let ft = max(0, min(1, t / 0.16))
        let nf = ft * ft * (3 - 2 * ft)
        let nh = notchHalf + (neckHalf - notchHalf) * nf
        let circ = abs(cd) < bulbR ? sqrt(bulbR * bulbR - cd * cd) : 0
        dropHalf = max(nh, circ)
      } else if cd < bulbR {
        dropHalf = sqrt(bulbR * bulbR - cd * cd)
      }
      dropHalf += (artHalf - dropHalf) * silBlend
      if t < 0.16 && dropHalf > notchHalf {
        let k = max(0, min(1, (silBlend - 0.35) / 0.65))
        let f = k + (1 - k) * (t / 0.16)
        dropHalf = notchHalf + (dropHalf - notchHalf) * f
      }
      dropHalf *= 1 + 0.03 * wob * sin(2 * .pi * (0.8 * t - ph * 1.2))
      halves[i] = dropHalf
    }
    for _ in 0..<2 {
      var sm = halves
      for i in 1..<(steps) { sm[i] = 0.25 * halves[i - 1] + 0.5 * halves[i] + 0.25 * halves[i + 1] }
      halves = sm
    }
    let mW = 96, mH = 192
    var mbuf = [UInt8](repeating: 0, count: mW * mH)
    if let mctx = CGContext(
      data: &mbuf, width: mW, height: mH, bitsPerComponent: 8, bytesPerRow: mW,
      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue
    ) {
      mctx.setFillColor(gray: 0, alpha: 1)
      mctx.fill(CGRect(x: 0, y: 0, width: mW, height: mH))
      let soft = max(4, min(front * 0.5, hA * 0.12))
      let scaleX = CGFloat(mW) / w
      for i in 0...steps {
        let t = CGFloat(i) / CGFloat(steps)
        let d = t * front
        let a = max(0, min(1, (front - d) / soft))
        if a <= 0 { continue }
        let half = max(0, halves[i]) * scaleX
        let f0 = (t * front) / hA
        let f1 = ((t + 1.0 / CGFloat(steps)) * front) / hA
        let y0 = CGFloat(mH) * (1 - f1)
        let y1 = CGFloat(mH) * (1 - f0)
        mctx.setFillColor(gray: a, alpha: 1)
        mctx.fill(CGRect(x: CGFloat(mW) * 0.5 - half, y: y0, width: half * 2, height: max(0.5, y1 - y0)))
      }
      if let maskImg = mctx.makeImage() {
        ctx.saveGState()
        ctx.interpolationQuality = .high
        ctx.clip(to: rA, mask: maskImg)
        ctx.draw(awake, in: rA)
        ctx.restoreGState()
      }
    }
  }

  /// A rect whose TOP corners are rounded by `radius` (the bottom stays square —
  /// the resting artwork carries its own bottom matte). Used to round the notch
  /// drop's top corners once it is detached from the notch.
  static func roundedTopPath(_ r: CGRect, radius: CGFloat) -> CGPath {
    let rad = max(0, min(radius, min(r.width, r.height) / 2))
    let p = CGMutablePath()
    p.move(to: CGPoint(x: r.minX, y: r.minY))
    p.addLine(to: CGPoint(x: r.minX, y: r.maxY - rad))
    p.addArc(center: CGPoint(x: r.minX + rad, y: r.maxY - rad), radius: rad,
             startAngle: .pi, endAngle: .pi / 2, clockwise: true)
    p.addLine(to: CGPoint(x: r.maxX - rad, y: r.maxY))
    p.addArc(center: CGPoint(x: r.maxX - rad, y: r.maxY - rad), radius: rad,
             startAngle: .pi / 2, endAngle: 0, clockwise: true)
    p.addLine(to: CGPoint(x: r.maxX, y: r.minY))
    p.closeSubpath()
    return p
  }

  static func drawNotchCover(_ ctx: CGContext, notch: NotchGeometry, r: CGFloat, top: CGFloat) {
    let n = notch.rect
    ctx.setFillColor(SkinGlyph.pitchBlack.cgColor)
    ctx.fill(n)
    let bottom = min(n.minY, top) - max(1.5, r * 0.03)
    ctx.fill(CGRect(x: n.minX, y: bottom, width: n.width, height: n.maxY - bottom))
  }

  static let pitchBlack = NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 1)

  static func drawGeneric(
    _ ctx: CGContext, c: CGPoint, r: CGFloat, look: SkinLook, state: String, level lvl: CGFloat, phase ph: CGFloat, focus fc: CGFloat
  ) {
    let bar = look.lookValue("bar", in: state) ?? "dot"
    let accent = look.accent
    let ink = look.ink(for: state)
    switch bar {
    case "lens":
      drawLens(ctx, c: c, r: r, look: look, state: state, level: lvl, phase: ph, focus: fc)
    case "reticle":
      drawReticle(ctx, c: c, r: r, look: look, state: state, level: lvl, phase: ph)
    case "wave":
      waveBars(ctx, c: c, r: r * 0.70, color: accent, level: lvl, phase: ph)
    case "dots":
      threeDots(ctx, c: c, r: r * 0.70, color: accent, phase: ph)
    case "spinner", "spin":
      spinArc(ctx, c: c, r: r * 0.72, width: max(1.4, r * 0.12), color: accent, phase: ph)
    case "pill":
      let box = CGRect(x: c.x - r * 0.85, y: c.y - r * 0.45, width: r * 1.7, height: r * 0.9)
      let path = CGPath(roundedRect: box, cornerWidth: r * 0.45, cornerHeight: r * 0.45, transform: nil)
      ctx.addPath(path)
      ctx.setFillColor((state == "idle" ? ink : accent).cgColor)
      ctx.fillPath()
    case "box":
      roundedBox(ctx, c: c, r: r * 0.62, color: accent, strokeWidth: max(1.2, r * 0.10))
    case "pulse":
      strokeCircle(ctx, c: c, r: r * (0.62 + 0.20 * lvl + 0.08 * sin(ph * 2 * .pi)), width: max(1.2, r * 0.10), color: accent)
      fillCircle(ctx, c: c, r: r * (0.24 + 0.18 * lvl), color: accent)
    default:
      fillCircle(ctx, c: c, r: r * 0.40, color: state == "idle" ? ink : accent)
    }
  }

  static func teBody(_ c: CGPoint, _ r: CGFloat) -> CGRect {
    let w = r * 1.94
    let h = w / 2.7
    return CGRect(x: c.x - w / 2, y: c.y - h / 2, width: w, height: h)
  }

  static func teScrews(_ ctx: CGContext, body: CGRect, r: CGFloat, head: NSColor, pin: NSColor) {
    let inset = body.height * 0.11
    let sr = max(0.8, r * 0.015)
    for sx in [body.minX + inset, body.maxX - inset] {
      for sy in [body.minY + inset, body.maxY - inset] {
        fillCircle(ctx, c: CGPoint(x: sx, y: sy), r: sr, color: head)
        fillCircle(ctx, c: CGPoint(x: sx, y: sy), r: sr * 0.42, color: pin)
      }
    }
  }

  static func paletteColor(_ look: SkinLook, _ key: String, _ fallback: NSColor) -> NSColor {
    guard let hex = look.palette[key] else { return fallback }
    return SkinLook.color(hex, fallback: fallback)
  }

  static func fillCircle(_ ctx: CGContext, c: CGPoint, r: CGFloat, color: NSColor) {
    guard r > 0 else { return }
    ctx.setFillColor(color.cgColor)
    ctx.fillEllipse(in: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2))
  }

  static func strokeCircle(_ ctx: CGContext, c: CGPoint, r: CGFloat, width: CGFloat, color: NSColor) {
    ctx.setStrokeColor(color.cgColor)
    ctx.setLineWidth(width)
    ctx.strokeEllipse(in: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2))
  }

  static func lensFlareRay(
    _ ctx: CGContext, c: CGPoint, halfLen: CGFloat, thick: CGFloat, angle: CGFloat,
    color: NSColor, alpha: CGFloat
  ) {
    guard halfLen > 0, thick > 0, alpha > 0 else { return }
    ctx.saveGState()
    ctx.translateBy(x: c.x, y: c.y)
    ctx.rotate(by: angle)
    ctx.scaleBy(x: halfLen, y: thick)
    let colors = [
      color.withAlphaComponent(min(1, alpha)).cgColor,
      color.withAlphaComponent(min(1, alpha * 0.45)).cgColor,
      color.withAlphaComponent(0).cgColor,
    ] as CFArray
    if let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 0.35, 1]) {
      ctx.drawRadialGradient(grad, startCenter: .zero, startRadius: 0, endCenter: .zero, endRadius: 1, options: [])
    }
    ctx.restoreGState()
  }

  static func radialGlow(_ ctx: CGContext, c: CGPoint, r: CGFloat, color: NSColor, alpha: CGFloat) {
    guard r > 0, alpha > 0 else { return }
    let colors = [
      color.withAlphaComponent(min(1, alpha)).cgColor,
      color.withAlphaComponent(min(1, alpha * 0.45)).cgColor,
      color.withAlphaComponent(0).cgColor,
    ] as CFArray
    guard let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 0.45, 1]) else { return }
    ctx.saveGState()
    ctx.addEllipse(in: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2))
    ctx.clip()
    ctx.drawRadialGradient(grad, startCenter: c, startRadius: 0, endCenter: c, endRadius: r, options: [])
    ctx.restoreGState()
  }

  static func strokeWaveRing(
    _ ctx: CGContext, c: CGPoint, r: CGFloat, width: CGFloat, color: NSColor,
    amount: CGFloat, phase ph: CGFloat
  ) {
    let steps = 144
    let path = CGMutablePath()
    let t = ph * 2 * .pi
    let m1 = 0.5 + 0.5 * sin(t)
    let m2 = 0.5 + 0.5 * sin(2 * t + 1.7)
    let m3 = 0.5 + 0.5 * sin(3 * t + 3.1)
    var w9 = 0.60 * (0.35 + 0.65 * m1)
    var w15 = 0.34 * (0.35 + 0.65 * m2)
    var w23 = 0.22 * (0.35 + 0.65 * m3)
    let norm = 0.673 / max(0.000_1, sqrt(w9 * w9 + w15 * w15 + w23 * w23))
    w9 *= norm; w15 *= norm; w23 *= norm
    let d1 = 0.35 * (m1 - 0.5) + 0.5 * t
    let d2 = 0.35 * (m2 - 0.5) - 0.6 * t
    let d3 = 0.35 * (m3 - 0.5) + 0.8 * t
    for i in 0...steps {
      let a = CGFloat(i) / CGFloat(steps) * 2 * .pi
      let wave: CGFloat =
        w9 * sin(9 * a + d1) +
        w15 * sin(15 * a + 0.6 + d2) +
        w23 * sin(23 * a + 1.3 + d3)
      let rad = r + amount * wave
      let p = CGPoint(x: c.x + cos(a) * rad, y: c.y + sin(a) * rad)
      if i == 0 { path.move(to: p) } else { path.addLine(to: p) }
    }
    path.closeSubpath()
    ctx.addPath(path)
    ctx.setStrokeColor(color.cgColor)
    ctx.setLineWidth(width)
    ctx.setLineJoin(.round)
    ctx.strokePath()
  }

  static func waveBars(_ ctx: CGContext, c: CGPoint, r: CGFloat, color: NSColor, level lvl: CGFloat, phase ph: CGFloat) {
    let count = 5
    let barW = r * 2 / CGFloat(count * 2 - 1)
    var x = c.x - r + barW / 2
    for i in 0..<count {
      let wave = 0.5 + 0.5 * sin(ph * 2 * .pi + CGFloat(i) * 0.9)
      let h = max(barW * 0.6, r * 2 * (0.12 + 0.88 * lvl * (0.35 + 0.65 * wave)))
      let rect = CGRect(x: x - barW / 2, y: c.y - h / 2, width: barW, height: h)
      let path = CGPath(roundedRect: rect, cornerWidth: barW * 0.45, cornerHeight: barW * 0.45, transform: nil)
      ctx.addPath(path)
      ctx.setFillColor(color.withAlphaComponent(0.65 + 0.35 * lvl).cgColor)
      ctx.fillPath()
      x += barW * 2
    }
  }

  static func spinArc(_ ctx: CGContext, c: CGPoint, r: CGFloat, width: CGFloat, color: NSColor, phase ph: CGFloat) {
    let start = ph * 2 * .pi
    let end = start + .pi * 0.9
    ctx.setStrokeColor(color.cgColor)
    ctx.setLineWidth(width)
    ctx.setLineCap(.round)
    ctx.addArc(center: c, radius: r, startAngle: start, endAngle: end, clockwise: false)
    ctx.strokePath()
    ctx.setLineCap(.butt)
  }

  static func reticleTicks(_ ctx: CGContext, c: CGPoint, ringR: CGFloat, width: CGFloat, color: NSColor) {
    let inner = ringR * 0.70
    let outer = ringR * 1.10
    for i in 0..<4 {
      let a = CGFloat(i) * .pi / 2
      ctx.move(to: CGPoint(x: c.x + cos(a) * inner, y: c.y + sin(a) * inner))
      ctx.addLine(to: CGPoint(x: c.x + cos(a) * outer, y: c.y + sin(a) * outer))
    }
    ctx.setStrokeColor(color.cgColor)
    ctx.setLineWidth(width)
    ctx.strokePath()
  }

  static func threeDots(_ ctx: CGContext, c: CGPoint, r: CGFloat, color: NSColor, phase ph: CGFloat) {
    for i in 0..<3 {
      let a = ph * 2 * .pi + CGFloat(i) * 0.9
      let alpha = 0.4 + 0.6 * (0.5 + 0.5 * sin(a))
      let x = c.x + (CGFloat(i) - 1) * r * 0.72
      fillCircle(ctx, c: CGPoint(x: x, y: c.y), r: r * 0.22, color: color.withAlphaComponent(alpha))
    }
  }

  static func roundedBox(_ ctx: CGContext, c: CGPoint, r: CGFloat, color: NSColor, strokeWidth: CGFloat) {
    let box = CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)
    let path = CGPath(roundedRect: box, cornerWidth: r * 0.25, cornerHeight: r * 0.25, transform: nil)
    ctx.addPath(path)
    ctx.setStrokeColor(color.cgColor)
    ctx.setLineWidth(strokeWidth)
    ctx.strokePath()
  }

  static func render(look: SkinLook, state: String, level: Double = 0, phase: Double = 0, size: Int = 128, height: Int? = nil, focus: Double = defaultFocus, muted: Bool = false, notch: NotchGeometry? = nil, morph: Double? = nil, hoverU: CGFloat? = nil) -> NSBitmapImageRep? {
    let artHeight = look.face.flatMap { faceAspect($0.image) }.map { Int((Double(size) / Double($0)).rounded()) }
    let hgt = height ?? artHeight ?? size
    guard size > 0, hgt > 0,
          let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: size,
            pixelsHigh: hgt,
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
    ctx.clear(CGRect(x: 0, y: 0, width: size, height: hgt))
    SkinGlyph.draw(
      in: ctx,
      rect: CGRect(x: 0, y: 0, width: size, height: hgt),
      look: look,
      state: state,
      level: level,
      phase: phase,
      focus: focus,
      muted: muted,
      notch: notch,
      morph: morph,
      hoverU: hoverU
    )
    gfx.flushGraphics()
    NSGraphicsContext.restoreGraphicsState()
    return rep
  }
}

enum SkinGlyphCLI {
  static func run(_ args: [String]) -> Int32? {
    guard args.contains("--glyph") || args.contains(where: { $0.hasPrefix("--glyph=") }) else { return nil }
    var expr: String?
    var state = "idle"
    var level = 0.0
    var phase = 0.0
    var focus = SkinGlyph.defaultFocus
    var muted = false
    var size = 128
    var morph: Double?
    var hoverU: CGFloat?
    var out: String?
    var i = 0
    while i < args.count {
      let a = args[i]
      if a == "--glyph" {
        if i + 1 < args.count, !args[i + 1].hasPrefix("--") { expr = args[i + 1]; i += 1 } else { expr = "" }
      } else if a.hasPrefix("--glyph=") {
        expr = String(a.dropFirst("--glyph=".count))
      } else if a == "--state", i + 1 < args.count { state = args[i + 1]; i += 1 }
      else if a == "--level", i + 1 < args.count { level = Double(args[i + 1]) ?? 0; i += 1 }
      else if a == "--phase", i + 1 < args.count { phase = Double(args[i + 1]) ?? 0; i += 1 }
      else if a == "--focus", i + 1 < args.count { focus = Double(args[i + 1]) ?? SkinGlyph.defaultFocus; i += 1 }
      else if a == "--muted" { muted = true }
      else if a == "--morph", i + 1 < args.count { morph = Double(args[i + 1]); i += 1 }
      else if a == "--hover", i + 1 < args.count { hoverU = CGFloat(Double(args[i + 1]) ?? 0.5); i += 1 }
      else if a == "--size", i + 1 < args.count { size = Int(args[i + 1]) ?? 128; i += 1 }
      else if a == "--out", i + 1 < args.count { out = args[i + 1]; i += 1 }
      i += 1
    }

    let root = SkysuitPaths.root()
    let cfg = SkinController.readConfig(root: root)
    var pool: [String: SkinManifest] = [:]
    for (id, skin) in Skins.loadDir(root.appendingPathComponent("skysuit/packages/skins/examples")) { pool[id] = skin }
    for (id, skin) in Skins.loadDir(root.appendingPathComponent(cfg.skinsDir)) { pool[id] = skin }
    let wanted = (expr?.isEmpty ?? true) ? cfg.skin : expr!
    guard let skin = Skins.resolve(Skins.parseMix(wanted), pool: pool, log: { FileHandle.standardError.write("\($0)\n".data(using: .utf8)!) }) else {
      print("glyph: no skins installed under \(root.path)")
      return 1
    }
    let look = SkinLook(skin: skin)
    let artHeight: Int? = look.face.flatMap { SkinGlyph.faceAspect($0.image) }.map { Int((Double(size) / Double($0)).rounded()) }
    guard let rep = SkinGlyph.render(look: look, state: state, level: level, phase: phase, size: size, height: artHeight, focus: focus, muted: muted, morph: morph, hoverU: hoverU) else {
      print("glyph: cannot render \(size)px bitmap")
      return 1
    }
    if let out {
      guard let png = rep.representation(using: .png, properties: [:]) else {
        print("glyph: cannot encode PNG")
        return 1
      }
      do {
        try png.write(to: URL(fileURLWithPath: out))
      } catch {
        print("glyph: cannot write \(out): \(error.localizedDescription)")
        return 1
      }
    }
    let probes = pixelProbes(rep)
    let where_ = out.map { " → \($0)" } ?? ""
    print("glyph \(look.id) state=\(state) level=\(level) phase=\(phase) focus=\(focus) muted=\(muted) \(size)x\(artHeight ?? size)\(where_)")
    print("  centre rgba=\(probes.centre)  ring rgba=\(probes.ring)  accent px=\(probes.accent)  white px=\(probes.white)  opaque px=\(probes.opaque)")
    return 0
  }

  struct Probes { let centre: String; let ring: String; let accent: Int; let white: Int; let opaque: Int }

  static func pixelProbes(_ rep: NSBitmapImageRep) -> Probes {
    let w = rep.pixelsWide, h = rep.pixelsHigh
    func rgba(_ x: Int, _ y: Int) -> (Int, Int, Int, Int) {
      let xx = max(0, min(w - 1, x)), yy = max(0, min(h - 1, y))
      guard let c = rep.colorAt(x: xx, y: yy)?.usingColorSpace(.sRGB) else { return (0, 0, 0, 0) }
      return (
        Int((c.redComponent * 255).rounded()),
        Int((c.greenComponent * 255).rounded()),
        Int((c.blueComponent * 255).rounded()),
        Int((c.alphaComponent * 255).rounded())
      )
    }
    func hex(_ p: (Int, Int, Int, Int)) -> String {
      String(format: "#%02x%02x%02x%02x", p.0, p.1, p.2, p.3)
    }
    let centre = rgba(w / 2, h / 2)
    let ring = rgba(w / 2 + Int(Double(w) * 0.45), h / 2)
    var accent = 0
    var white = 0
    var opaque = 0
    let cr = centre.0, cg = centre.1, cb = centre.2
    for y in 0..<h {
      for x in 0..<w {
        let p = rgba(x, y)
        if p.3 > 12 { opaque += 1 }
        if p.3 > 90 && p.0 > 180 && p.1 > 180 && p.2 > 180 { white += 1 }
        if p.3 > 40 {
          let dominantCentre = (cr >= cg && cr >= cb) || (cg >= cr && cg >= cb) || (cb >= cr && cb >= cg)
          if dominantCentre {
            let redish = cr >= cg && cr >= cb && p.0 > p.1 + 12 && p.0 > p.2 + 12
            let greenish = cg >= cr && cg >= cb && p.1 > p.0 + 12 && p.1 > p.2 + 12
            let blueish = cb >= cr && cb >= cg && p.2 > p.0 + 12 && p.2 > p.1 + 12
            if redish || greenish || blueish { accent += 1 }
          }
        }
      }
    }
    return Probes(centre: hex(centre), ring: hex(ring), accent: accent, white: white, opaque: opaque)
  }
}
