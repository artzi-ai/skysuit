import AppKit
import Foundation

extension SkinGlyph {
  static func drawNotchWings(
    _ ctx: CGContext, c: CGPoint, r: CGFloat, look: SkinLook, state: String,
    level lvl: CGFloat, phase ph: CGFloat, notch: NotchGeometry? = nil
  ) {
    let accent = look.accent
    let surfaceHi = paletteColor(look, "surface-hi", NSColor(srgbRed: 0.09, green: 0.10, blue: 0.12, alpha: 1))
    let chrome = paletteColor(look, "chrome", NSColor(srgbRed: 0.64, green: 0.78, blue: 0.93, alpha: 1))
    let steel = paletteColor(look, "steel", NSColor(srgbRed: 0.42, green: 0.49, blue: 0.55, alpha: 1))
    let sky = paletteColor(look, "sky", NSColor(srgbRed: 0.62, green: 0.73, blue: 0.83, alpha: 1))
    let glowColor = paletteColor(look, "glow", accent)
    let core = paletteColor(look, "core", NSColor(srgbRed: 0.90, green: 0.98, blue: 1.0, alpha: 1))
    let lensColor = paletteColor(look, "lens", NSColor(srgbRed: 0.10, green: 0.11, blue: 0.14, alpha: 1))
    let glowParam = CGFloat(look.behaviourParam("notch-wings", "glow") ?? 0.7)
    let top = c.y + r
    let flicker = 0.5 + 0.5 * sin(ph * 2 * .pi)
    let speech: CGFloat = state == "listening" ? SkinGlyph.speechEnvelope(lvl) : 0

    let lit: CGFloat
    switch state {
    case "listening": lit = 0.55 + 0.45 * speech
    case "acting": lit = 1.0
    case "thinking": lit = 0.55 + 0.15 * flicker
    default: lit = 0.40 + 0.08 * flicker
    }

    let halfSpan = r * 1.0
    let tipY = top
    let podHalf = r * 0.22
    let podWaist = r * 0.18
    let podMidY = top - r * 0.11
    let podTipY = top - r * 0.22
    let wingLowY = top - r * 0.070
    let wingRootX = r * 0.56

    func wingPath(_ side: CGFloat) -> CGPath {
      let p = CGMutablePath()
      p.move(to: CGPoint(x: c.x + side * podHalf * 0.92, y: top))
      p.addLine(to: CGPoint(x: c.x + side * halfSpan, y: tipY))
      p.addCurve(
        to: CGPoint(x: c.x + side * wingRootX, y: wingLowY),
        control1: CGPoint(x: c.x + side * halfSpan * 0.90, y: top - r * 0.065),
        control2: CGPoint(x: c.x + side * (wingRootX + 0.14 * r), y: wingLowY)
      )
      p.addCurve(
        to: CGPoint(x: c.x, y: podTipY),
        control1: CGPoint(x: c.x + side * (podHalf + 0.03 * r), y: top - r * 0.12),
        control2: CGPoint(x: c.x + side * 0.06 * r, y: top - r * 0.20)
      )
      p.addLine(to: CGPoint(x: c.x + side * podHalf * 0.92, y: top))
      p.closeSubpath()
      return p
    }

    func wingEdge(_ side: CGFloat) -> CGPath {
      let p = CGMutablePath()
      p.move(to: CGPoint(x: c.x + side * wingRootX, y: wingLowY))
      p.addCurve(
        to: CGPoint(x: c.x + side * halfSpan, y: tipY),
        control1: CGPoint(x: c.x + side * (wingRootX + 0.14 * r), y: wingLowY),
        control2: CGPoint(x: c.x + side * halfSpan * 0.90, y: top - r * 0.065)
      )
      return p
    }

    radialGlow(
      ctx, c: CGPoint(x: c.x, y: top - r * 0.13), r: r * (0.26 + 0.05 * lit),
      color: glowColor, alpha: min(1, (0.05 + 0.10 * lit) * (0.5 + 0.7 * glowParam))
    )

    for side: CGFloat in [-1, 1] {
      ctx.saveGState()
      ctx.addPath(wingPath(side))
      ctx.clip()
      if let grad = CGGradient(
        colorsSpace: CGColorSpaceCreateDeviceRGB(),
        colors: [surfaceHi.cgColor, steel.cgColor, sky.cgColor, chrome.cgColor] as CFArray,
        locations: [0, 0.40, 0.78, 1]
      ) {
        ctx.drawLinearGradient(
          grad,
          start: CGPoint(x: c.x, y: top),
          end: CGPoint(x: c.x, y: wingLowY),
          options: [.drawsAfterEndLocation]
        )
      }
      if let fade = CGGradient(
        colorsSpace: CGColorSpaceCreateDeviceRGB(),
        colors: [NSColor.white.withAlphaComponent(0.55).cgColor, NSColor.white.withAlphaComponent(0).cgColor] as CFArray,
        locations: [0, 1]
      ) {
        ctx.drawLinearGradient(
          fade,
          start: CGPoint(x: c.x + side * podHalf, y: c.y),
          end: CGPoint(x: c.x + side * (wingRootX + 0.16 * r), y: c.y),
          options: []
        )
      }
      radialGlow(
        ctx, c: CGPoint(x: c.x + side * r * 0.60, y: top - r * 0.048), r: r * 0.13,
        color: NSColor.white, alpha: 0.18 + 0.10 * lit
      )
      ctx.restoreGState()
    }

    for side: CGFloat in [-1, 1] {
      ctx.saveGState()
      ctx.addPath(wingEdge(side))
      ctx.setLineWidth(max(1, r * 0.030))
      ctx.setLineCap(.round)
      ctx.replacePathWithStrokedPath()
      ctx.clip()
      if let g = CGGradient(
        colorsSpace: CGColorSpaceCreateDeviceRGB(),
        colors: [NSColor.white.withAlphaComponent(0.95).cgColor, chrome.withAlphaComponent(0.75).cgColor, steel.withAlphaComponent(0.30).cgColor] as CFArray,
        locations: [0, 0.45, 1]
      ) {
        ctx.drawLinearGradient(
          g,
          start: CGPoint(x: c.x + side * wingRootX, y: wingLowY),
          end: CGPoint(x: c.x + side * halfSpan, y: tipY),
          options: [.drawsAfterEndLocation]
        )
      }
      ctx.restoreGState()
      ctx.saveGState()
      ctx.addPath(wingEdge(side))
      ctx.setStrokeColor(accent.withAlphaComponent(min(1, (0.10 + 0.20 * lit) * (0.5 + 0.5 * glowParam))).cgColor)
      ctx.setLineWidth(max(1, r * 0.060))
      ctx.setLineCap(.round)
      ctx.strokePath()
      ctx.addPath(wingEdge(side))
      ctx.setStrokeColor(accent.withAlphaComponent(min(1, (0.30 + 0.55 * lit) * (0.6 + 0.5 * glowParam))).cgColor)
      ctx.setLineWidth(max(1, r * 0.016))
      ctx.setLineCap(.round)
      ctx.strokePath()
      ctx.restoreGState()
    }

    let pod = CGMutablePath()
    pod.move(to: CGPoint(x: c.x - podHalf, y: top))
    pod.addLine(to: CGPoint(x: c.x + podHalf, y: top))
    pod.addCurve(
      to: CGPoint(x: c.x + podWaist, y: podMidY),
      control1: CGPoint(x: c.x + podHalf, y: top - r * 0.06),
      control2: CGPoint(x: c.x + podWaist, y: podMidY + r * 0.03)
    )
    pod.addCurve(
      to: CGPoint(x: c.x, y: podTipY),
      control1: CGPoint(x: c.x + podWaist, y: top - r * 0.17),
      control2: CGPoint(x: c.x + r * 0.09, y: podTipY + r * 0.03)
    )
    pod.addCurve(
      to: CGPoint(x: c.x - podWaist, y: podMidY),
      control1: CGPoint(x: c.x - r * 0.09, y: podTipY + r * 0.03),
      control2: CGPoint(x: c.x - podWaist, y: top - r * 0.17)
    )
    pod.addCurve(
      to: CGPoint(x: c.x - podHalf, y: top),
      control1: CGPoint(x: c.x - podWaist, y: podMidY + r * 0.03),
      control2: CGPoint(x: c.x - podHalf, y: top - r * 0.06)
    )
    pod.closeSubpath()
    ctx.saveGState()
    ctx.addPath(pod)
    ctx.setFillColor(SkinGlyph.pitchBlack.cgColor)
    ctx.fillPath()
    ctx.restoreGState()

    let cam = CGPoint(x: c.x, y: top - r * 0.080)
    fillCircle(ctx, c: cam, r: r * 0.034, color: lensColor)
    strokeCircle(ctx, c: cam, r: r * 0.034, width: max(1, r * 0.010), color: chrome.withAlphaComponent(0.42))
    fillCircle(
      ctx, c: CGPoint(x: cam.x - r * 0.010, y: cam.y + r * 0.010), r: r * 0.009,
      color: chrome.withAlphaComponent(0.55)
    )

    let eyeDx = r * 0.072
    let eyeY = top - r * 0.150
    let eyeW = r * (0.066 + 0.024 * speech)
    let eyeH = r * (0.030 + 0.012 * speech)
    let cantDeg: CGFloat = 14
    let scan = 0.5 + 0.5 * sin(ph * 2 * .pi)
    for side: CGFloat in [-1, 1] {
      let share: CGFloat = state == "thinking" ? (side < 0 ? 0.35 + 0.65 * scan : 0.35 + 0.65 * (1 - scan)) : 1
      let eyeLit = min(1, lit * share)
      let ex = c.x + side * eyeDx
      radialGlow(
        ctx, c: CGPoint(x: ex, y: eyeY), r: r * (0.075 + 0.030 * eyeLit),
        color: glowColor, alpha: min(1, (0.16 + 0.34 * eyeLit) * (0.6 + 0.5 * glowParam))
      )
      ctx.saveGState()
      ctx.translateBy(x: ex, y: eyeY)
      ctx.rotate(by: side * cantDeg * .pi / 180)
      let almond = CGMutablePath()
      almond.move(to: CGPoint(x: -eyeW / 2, y: 0))
      almond.addQuadCurve(to: CGPoint(x: eyeW / 2, y: 0), control: CGPoint(x: 0, y: eyeH * 0.72))
      almond.addQuadCurve(to: CGPoint(x: -eyeW / 2, y: 0), control: CGPoint(x: 0, y: -eyeH * 0.42))
      almond.closeSubpath()
      ctx.addPath(almond)
      ctx.setFillColor(accent.withAlphaComponent(min(1, 0.55 + 0.45 * eyeLit)).cgColor)
      ctx.fillPath()
      let coreW = eyeW * 0.56
      let corePath = CGMutablePath()
      corePath.move(to: CGPoint(x: -coreW / 2, y: 0))
      corePath.addQuadCurve(to: CGPoint(x: coreW / 2, y: 0), control: CGPoint(x: 0, y: eyeH * 0.36))
      corePath.addQuadCurve(to: CGPoint(x: -coreW / 2, y: 0), control: CGPoint(x: 0, y: -eyeH * 0.20))
      corePath.closeSubpath()
      ctx.addPath(corePath)
      ctx.setFillColor(core.withAlphaComponent(min(1, 0.35 + 0.65 * eyeLit)).cgColor)
      ctx.fillPath()
      ctx.restoreGState()
    }

    if state == "thinking" {
      for side: CGFloat in [-1, 1] {
        let lead: CGFloat = side < 0 ? scan : (1 - scan)
        let x = c.x + side * (podHalf + (halfSpan - podHalf) * (0.10 + 0.70 * lead))
        radialGlow(
          ctx, c: CGPoint(x: x, y: wingLowY + r * 0.02), r: r * 0.14,
          color: accent, alpha: min(1, 0.35 + 0.5 * glowParam) * (0.25 + 0.75 * lead)
        )
      }
    }
  }
}
