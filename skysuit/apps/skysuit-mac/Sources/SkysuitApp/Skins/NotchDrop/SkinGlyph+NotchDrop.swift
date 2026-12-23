import AppKit
import Foundation

extension SkinGlyph {
  static func drawNotchDrop(
    _ ctx: CGContext, c: CGPoint, r: CGFloat, look: SkinLook, state: String,
    level lvl: CGFloat, phase ph: CGFloat, notch: NotchGeometry? = nil
  ) {
    let accent = look.accent
    let rim = paletteColor(look, "rim", NSColor(srgbRed: 0.33, green: 0.37, blue: 0.41, alpha: 1))
    let visorColor = paletteColor(look, "visor", NSColor(srgbRed: 0.02, green: 0.02, blue: 0.03, alpha: 1))
    let glowColor = paletteColor(look, "glow", accent)
    let core = paletteColor(look, "core", NSColor(srgbRed: 0.88, green: 0.96, blue: 1.0, alpha: 1))
    let led = paletteColor(look, "led", NSColor(srgbRed: 0.13, green: 0.77, blue: 0.37, alpha: 1))
    let glowParam = CGFloat(look.behaviourParam("notch-face", "glow") ?? 0.7)
    let top = c.y + r
    let flicker = 0.5 + 0.5 * sin(ph * 2 * .pi)
    let speech: CGFloat = state == "listening" ? SkinGlyph.speechEnvelope(lvl) : 0

    let lit: CGFloat
    switch state {
    case "listening": lit = 0.62 + 0.38 * speech
    case "acting": lit = 1.0
    case "thinking": lit = 0.58
    default: lit = 0.42 + 0.08 * flicker
    }

    if state == "idle" {
      let w = r * 2.0, h = r * 0.56
      let tab = CGRect(x: c.x - w / 2, y: top - h, width: w, height: h)
      let rad = r * 0.26
      let tabPath = CGMutablePath()
      tabPath.move(to: CGPoint(x: tab.minX, y: tab.maxY))
      tabPath.addLine(to: CGPoint(x: tab.maxX, y: tab.maxY))
      tabPath.addLine(to: CGPoint(x: tab.maxX, y: tab.minY + rad))
      tabPath.addArc(
        center: CGPoint(x: tab.maxX - rad, y: tab.minY + rad), radius: rad,
        startAngle: 0, endAngle: -.pi / 2, clockwise: true)
      tabPath.addLine(to: CGPoint(x: tab.minX + rad, y: tab.minY))
      tabPath.addArc(
        center: CGPoint(x: tab.minX + rad, y: tab.minY + rad), radius: rad,
        startAngle: -.pi / 2, endAngle: .pi, clockwise: true)
      tabPath.closeSubpath()

      ctx.saveGState()
      ctx.addPath(tabPath)
      ctx.setFillColor(SkinGlyph.pitchBlack.cgColor)
      ctx.fillPath()
      ctx.restoreGState()
      ctx.saveGState()
      ctx.addPath(tabPath)
      ctx.setStrokeColor(rim.withAlphaComponent(0.45).cgColor)
      ctx.setLineWidth(max(1, r * 0.02))
      ctx.strokePath()
      ctx.restoreGState()

      let lipY = tab.minY + r * 0.03
      let lipW = w / 2 - rad * 0.8
      for (sw, a) in [(r * 0.14, 0.10), (r * 0.045, 0.36)] as [(CGFloat, CGFloat)] {
        ctx.saveGState()
        ctx.setStrokeColor(accent.withAlphaComponent(min(1, a * (0.6 + 0.4 * lit))).cgColor)
        ctx.setLineWidth(max(1, sw))
        ctx.setLineCap(.round)
        ctx.move(to: CGPoint(x: c.x - lipW, y: lipY))
        ctx.addLine(to: CGPoint(x: c.x + lipW, y: lipY))
        ctx.strokePath()
        ctx.restoreGState()
      }

      let camR = r * 0.075
      let cam = CGPoint(x: c.x, y: top - h * 0.34)
      fillCircle(ctx, c: cam, r: camR, color: visorColor)
      strokeCircle(ctx, c: cam, r: camR, width: max(1, r * 0.016), color: rim.withAlphaComponent(0.5))
      fillCircle(ctx, c: CGPoint(x: c.x, y: top - h * 0.12), r: r * 0.028, color: led.withAlphaComponent(0.85))

      let eyeR = r * 0.085
      let eyeY = top - h * 0.50
      for sx: CGFloat in [-1, 1] {
        let p = CGPoint(x: c.x + sx * r * 0.31, y: eyeY)
        radialGlow(ctx, c: p, r: r * 0.32, color: glowColor, alpha: min(1, glowParam * (0.30 + 0.55 * lit)))
        fillCircle(ctx, c: p, r: eyeR, color: accent.withAlphaComponent(0.82 + 0.18 * lit))
        fillCircle(ctx, c: p, r: eyeR * 0.52, color: core.withAlphaComponent(0.9))
      }
      return
    }

    let neckHalf = r * 0.30
    let bulbHalf = r * 0.65
    let bulbCY = top - r * 1.12
    let pod = CGMutablePath()
    pod.move(to: CGPoint(x: c.x - neckHalf, y: top))
    pod.addCurve(
      to: CGPoint(x: c.x - bulbHalf, y: bulbCY),
      control1: CGPoint(x: c.x - neckHalf, y: top - r * 0.55),
      control2: CGPoint(x: c.x - bulbHalf, y: bulbCY + r * 0.42)
    )
    pod.addArc(center: CGPoint(x: c.x, y: bulbCY), radius: bulbHalf, startAngle: .pi, endAngle: 0, clockwise: false)
    pod.addCurve(
      to: CGPoint(x: c.x + neckHalf, y: top),
      control1: CGPoint(x: c.x + bulbHalf, y: bulbCY + r * 0.42),
      control2: CGPoint(x: c.x + neckHalf, y: top - r * 0.55)
    )
    pod.closeSubpath()

    radialGlow(
      ctx, c: CGPoint(x: c.x, y: bulbCY - bulbHalf * 0.92), r: r * 0.55, color: glowColor,
      alpha: min(1, (0.10 + 0.22 * lit) * (0.5 + 0.7 * glowParam))
    )

    ctx.saveGState()
    ctx.addPath(pod)
    ctx.setFillColor(SkinGlyph.pitchBlack.cgColor)
    ctx.fillPath()
    ctx.restoreGState()
    ctx.saveGState()
    ctx.addPath(pod)
    ctx.setStrokeColor(rim.withAlphaComponent(0.55).cgColor)
    ctx.setLineWidth(max(1, r * 0.02))
    ctx.strokePath()
    ctx.restoreGState()

    let cam = CGPoint(x: c.x, y: top - r * 0.19)
    fillCircle(ctx, c: cam, r: r * 0.075, color: visorColor)
    strokeCircle(ctx, c: cam, r: r * 0.075, width: max(1, r * 0.016), color: rim.withAlphaComponent(0.45))
    fillCircle(ctx, c: CGPoint(x: c.x, y: top - r * 0.055), r: r * 0.032, color: led.withAlphaComponent(0.9))

    let visorW = r * 0.92, visorH = r * 0.70
    let visorCY = bulbCY + r * 0.04
    let visorRect = CGRect(x: c.x - visorW / 2, y: visorCY - visorH / 2, width: visorW, height: visorH)
    let visorPath = CGPath(roundedRect: visorRect, cornerWidth: r * 0.24, cornerHeight: r * 0.24, transform: nil)
    ctx.saveGState()
    ctx.addPath(visorPath)
    ctx.setFillColor(visorColor.cgColor)
    ctx.fillPath()
    ctx.addPath(visorPath)
    ctx.setStrokeColor(rim.withAlphaComponent(0.40).cgColor)
    ctx.setLineWidth(max(1, r * 0.018))
    ctx.strokePath()
    ctx.restoreGState()

    let scan: CGFloat = 0.5 + 0.5 * sin(ph * 2 * .pi)
    let eyeW = r * 0.14
    let eyeH = r * (0.30 + 0.04 * (state == "thinking" ? scan : 0))
    let eyeCY = visorCY + r * 0.10
    for sx: CGFloat in [-1, 1] {
      let share: CGFloat = state == "thinking" ? (sx < 0 ? 0.40 + 0.60 * scan : 0.40 + 0.60 * (1 - scan)) : 1
      let eyeLit = lit * share
      let ex = c.x + sx * r * 0.20
      let rect = CGRect(x: ex - eyeW / 2, y: eyeCY - eyeH / 2, width: eyeW, height: eyeH)
      radialGlow(
        ctx, c: CGPoint(x: ex, y: eyeCY), r: r * 0.30, color: glowColor,
        alpha: min(1, glowParam * (0.35 + 0.55 * eyeLit))
      )
      let eyePath = CGPath(roundedRect: rect, cornerWidth: eyeW / 2, cornerHeight: eyeW / 2, transform: nil)
      ctx.addPath(eyePath)
      ctx.setFillColor(accent.withAlphaComponent(0.35 + 0.65 * eyeLit).cgColor)
      ctx.fillPath()
      let inner = rect.insetBy(dx: eyeW * 0.24, dy: eyeH * 0.20)
      let innerPath = CGPath(
        roundedRect: inner, cornerWidth: inner.width / 2, cornerHeight: inner.width / 2, transform: nil
      )
      ctx.addPath(innerPath)
      ctx.setFillColor(core.withAlphaComponent(0.30 + 0.70 * eyeLit).cgColor)
      ctx.fillPath()
    }

    let mouthCY = visorCY - r * 0.30
    radialGlow(
      ctx, c: CGPoint(x: c.x, y: mouthCY), r: r * (0.30 + 0.10 * speech), color: glowColor,
      alpha: min(1, (0.10 + 0.25 * lit) * (0.5 + 0.7 * glowParam))
    )
    ctx.saveGState()
    ctx.setStrokeColor(accent.withAlphaComponent(0.70 + 0.30 * lit).cgColor)
    ctx.setLineWidth(max(1, r * (0.045 + 0.030 * speech)))
    ctx.setLineCap(.round)
    if state == "thinking" {
      let mw = r * 0.30
      ctx.move(to: CGPoint(x: c.x - mw / 2, y: mouthCY))
      ctx.addLine(to: CGPoint(x: c.x + mw / 2, y: mouthCY))
    } else {
      let mouthR = r * (0.19 + 0.09 * speech)
      ctx.addArc(
        center: CGPoint(x: c.x, y: mouthCY + mouthR * 0.55), radius: mouthR,
        startAngle: .pi * 1.12, endAngle: .pi * 1.88, clockwise: false
      )
    }
    ctx.strokePath()
    ctx.restoreGState()
  }

  static func drawNotchDropGlow(
    _ ctx: CGContext, rect r: CGRect, mask img: CGImage, look: SkinLook,
    state: String, lvl: CGFloat, ph: CGFloat, compact: Bool, muted: Bool = false,
    hoverU: CGFloat? = nil
  ) {
    let accent = look.accent
    let glowColor = paletteColor(look, "glow", accent)
    let core = paletteColor(look, "core", NSColor(srgbRed: 0.88, green: 0.96, blue: 1.0, alpha: 1))
    let led = paletteColor(look, "led", NSColor(srgbRed: 0.13, green: 0.77, blue: 0.37, alpha: 1))
    let glowParam = CGFloat(look.behaviourParam("notch-face", "glow") ?? 0.7)
    let flicker = 0.5 + 0.5 * sin(ph * 2 * .pi)
    let speech: CGFloat = state == "listening" ? SkinGlyph.speechEnvelope(lvl) : 0
    let lit: CGFloat
    switch state {
    case "listening": lit = 0.62 + 0.38 * speech
    case "acting": lit = 1.0
    case "thinking": lit = 0.58
    default: lit = 0.42 + 0.08 * flicker
    }
    func point(_ u: CGFloat, _ v: CGFloat) -> CGPoint {
      CGPoint(x: r.minX + u * r.width, y: r.maxY - v * r.height)
    }
    let eyeU: [CGFloat] = compact ? [0.338, 0.654] : [0.330, 0.634]
    let eyeV: CGFloat = compact ? 0.473 : 0.556
    let scan: CGFloat = 0.5 + 0.5 * sin(ph * 2 * .pi)
    ctx.saveGState()
    ctx.clip(to: r, mask: img)
    ctx.setBlendMode(.plusLighter)
    for (i, u) in eyeU.enumerated() {
      let share: CGFloat = state == "thinking" ? (i == 0 ? 0.45 + 0.55 * scan : 0.45 + 0.55 * (1 - scan)) : 1
      let e = lit * share * (0.85 + 0.35 * glowParam)
      let p = point(u, eyeV)
      radialGlow(ctx, c: p, r: r.height * (compact ? 0.08 : 0.10), color: core, alpha: min(1, 0.18 * e))
      radialGlow(ctx, c: p, r: r.height * (compact ? 0.16 : 0.19), color: glowColor, alpha: min(1, 0.26 * e))
    }
    if compact {
      if SkinGlyph.speechEnvelope(lvl) <= 0.02 {
        let lipY = r.maxY - 0.838 * r.height
        let muteScale: CGFloat = muted ? 0.35 : 1
        ctx.setStrokeColor(accent.withAlphaComponent(min(1, 0.14 * lit * muteScale)).cgColor)
        ctx.setLineWidth(max(1, r.height * 0.05))
        ctx.setLineCap(.round)
        ctx.move(to: CGPoint(x: r.minX + 0.14 * r.width, y: lipY))
        ctx.addLine(to: CGPoint(x: r.maxX - 0.14 * r.width, y: lipY))
        ctx.strokePath()
      }
      if let hu = hoverU {
        ctx.setFillColor(glowColor.withAlphaComponent(min(1, 0.16 * lit)).cgColor)
        ctx.fill(r)
        radialGlow(ctx, c: point(max(0.06, min(0.94, hu)), 0.5), r: r.height * 0.65,
                   color: glowColor, alpha: min(1, 0.24 * lit))
      }
    } else {
      radialGlow(ctx, c: point(0.479, 0.80), r: r.height * (0.10 + 0.06 * speech), color: glowColor,
                 alpha: min(1, (0.12 + 0.30 * speech + 0.12 * lit) * (0.5 + 0.7 * glowParam)))
    }
    fillCircle(ctx, c: point(0.5, compact ? 0.055 : 0.012), r: max(1.2, r.width * 0.008),
               color: led.withAlphaComponent(0.9))
    ctx.restoreGState()
  }

  static func drawNotchDropRimOff(_ ctx: CGContext, rect r: CGRect, mask img: CGImage) {
    drawNotchDropRimCover(ctx, rect: r, mask: img, alpha: 1)
  }

  static func drawNotchDropRimDim(_ ctx: CGContext, rect r: CGRect, mask img: CGImage) {
    drawNotchDropRimCover(ctx, rect: r, mask: img, alpha: notchDropMutedRimAlpha)
  }

  static func drawNotchDropRimCover(_ ctx: CGContext, rect r: CGRect, mask img: CGImage, alpha: CGFloat) {
    ctx.saveGState()
    ctx.clip(to: r, mask: img)
    ctx.setFillColor(SkinGlyph.pitchBlack.withAlphaComponent(alpha).cgColor)
    let bandTop = r.maxY - 0.63 * r.height
    ctx.fill(CGRect(x: r.minX, y: r.minY, width: r.width, height: max(0, bandTop - r.minY)))
    ctx.restoreGState()
  }

  static func drawNotchDropPickup(
    _ ctx: CGContext, rect r: CGRect, look: SkinLook, compact: Bool, speech: CGFloat, ph: CGFloat
  ) {
    guard speech > 0.02 else { return }
    let accent = look.accent
    let glowColor = paletteColor(look, "glow", accent)
    let lineV: CGFloat = compact ? 0.838 : 0.80
    let u0: CGFloat = compact ? 0.09 : 0.385
    let u1: CGFloat = compact ? 0.91 : 0.615
    let lineY = r.maxY - lineV * r.height
    let maxH = r.height * (compact ? 0.42 : 0.16)
    let floorY = lineY - maxH - 4
    ctx.saveGState()
    ctx.clip(to: CGRect(x: r.minX, y: floorY, width: r.width, height: max(0, lineY - floorY)))
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.setBlendMode(.plusLighter)
    let steps = 96
    let lineW = max(1.2, r.height * (compact ? 0.040 : 0.013))
    let amp = maxH * speech
    func depth(_ t: CGFloat) -> CGFloat {
      let w =
          0.52 * sin(2 * .pi * (4.1 * t - 0.9 * ph))
        + 0.30 * sin(2 * .pi * (7.3 * t + 1.3 * ph) + 1.1)
        + 0.18 * sin(2 * .pi * (11.9 * t - 1.7 * ph) + 2.3)
      let win = sin(.pi * t)
      return amp * win * (0.5 + 0.5 * w)
    }
    for pass in 0..<2 {
      let lw: CGFloat = pass == 0 ? lineW * 3.4 : lineW
      let col: NSColor = pass == 0 ? glowColor : accent
      let a: CGFloat = pass == 0 ? min(1, 0.14 + 0.26 * speech) : min(1, 0.50 + 0.45 * speech)
      ctx.setStrokeColor(col.withAlphaComponent(a).cgColor)
      ctx.setLineWidth(lw)
      ctx.beginPath()
      for i in 0...steps {
        let t = CGFloat(i) / CGFloat(steps)
        let u = u0 + (u1 - u0) * t
        let p = CGPoint(x: r.minX + u * r.width, y: lineY - depth(t))
        if i == 0 { ctx.move(to: p) } else { ctx.addLine(to: p) }
      }
      ctx.strokePath()
    }
    ctx.restoreGState()
  }

  static let notchDropMutedRimAlpha: CGFloat = 0.62
}
