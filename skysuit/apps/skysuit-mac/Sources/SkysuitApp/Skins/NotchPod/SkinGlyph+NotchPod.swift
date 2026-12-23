import AppKit
import Foundation

extension SkinGlyph {
  static func drawNotchPod(
    _ ctx: CGContext, c: CGPoint, r: CGFloat, look: SkinLook, state: String,
    level lvl: CGFloat, phase ph: CGFloat, notch: NotchGeometry? = nil
  ) {
    let accent = look.accent
    let visor = paletteColor(look, "visor", NSColor(srgbRed: 0.008, green: 0.016, blue: 0.024, alpha: 1))
    let seam = paletteColor(look, "seam", NSColor(srgbRed: 0.23, green: 0.24, blue: 0.26, alpha: 1))
    let glowParam = CGFloat(look.behaviourParam("notch-pod", "glow") ?? 0.6)
    let cantDeg = CGFloat(look.behaviourParam("notch-pod", "cant") ?? 6)
    let fine = r >= 24
    let flicker = 0.5 + 0.5 * sin(ph * 2 * .pi)
    let speech: CGFloat = state == "listening" ? SkinGlyph.speechEnvelope(lvl) : 0

    let lit: CGFloat
    switch state {
    case "listening": lit = 0.55 + 0.45 * speech
    case "acting": lit = 1.0
    case "thinking": lit = 0.55 + 0.15 * flicker
    default: lit = 0.40 + 0.08 * flicker
    }

    let halfW = r * 0.97
    let top = c.y + r
    let shoulderTop = r * 1.0
    let chamferY = c.y + 0.85 * r
    let flankBottom = c.y + 0.34 * r
    let wingIn = r * 0.64
    let wingY = c.y + 0.12 * r
    let chinControlY = c.y - 0.16 * r
    let pod = CGMutablePath()
    pod.move(to: CGPoint(x: c.x - shoulderTop, y: top))
    pod.addLine(to: CGPoint(x: c.x + shoulderTop, y: top))
    pod.addLine(to: CGPoint(x: c.x + halfW, y: chamferY))
    pod.addLine(to: CGPoint(x: c.x + halfW, y: flankBottom))
    pod.addQuadCurve(
      to: CGPoint(x: c.x + wingIn, y: wingY),
      control: CGPoint(x: c.x + halfW, y: wingY)
    )
    pod.addQuadCurve(
      to: CGPoint(x: c.x - wingIn, y: wingY),
      control: CGPoint(x: c.x, y: chinControlY)
    )
    pod.addQuadCurve(
      to: CGPoint(x: c.x - halfW, y: flankBottom),
      control: CGPoint(x: c.x - halfW, y: wingY)
    )
    pod.addLine(to: CGPoint(x: c.x - halfW, y: chamferY))
    pod.closeSubpath()

    let chinDip = wingY + (chinControlY - wingY) * 0.5
    radialGlow(
      ctx, c: CGPoint(x: c.x, y: chinDip - 0.05 * r), r: r * (0.30 + 0.08 * lit),
      color: accent, alpha: min(1, (0.10 + 0.20 * lit) * (0.55 + 0.75 * glowParam))
    )

    ctx.saveGState()
    ctx.beginPath()
    ctx.addPath(pod)
    ctx.setFillColor(SkinGlyph.pitchBlack.cgColor)
    ctx.fillPath()
    ctx.addPath(pod)
    ctx.clip()
    ctx.addPath(pod)
    ctx.setStrokeColor(NSColor.black.withAlphaComponent(0.32).cgColor)
    ctx.setLineWidth(max(1, r * 0.045))
    ctx.strokePath()
    ctx.restoreGState()

    ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.16).cgColor)
    ctx.setLineWidth(max(1, r * 0.018))
    ctx.move(to: CGPoint(x: c.x - shoulderTop, y: top - 0.030 * r))
    ctx.addLine(to: CGPoint(x: c.x - halfW + 0.020 * r, y: chamferY))
    ctx.addLine(to: CGPoint(x: c.x - halfW + 0.020 * r, y: flankBottom - 0.06 * r))
    ctx.strokePath()
    ctx.move(to: CGPoint(x: c.x + shoulderTop, y: top - 0.030 * r))
    ctx.addLine(to: CGPoint(x: c.x + halfW - 0.020 * r, y: chamferY))
    ctx.addLine(to: CGPoint(x: c.x + halfW - 0.020 * r, y: flankBottom - 0.06 * r))
    ctx.strokePath()

    if fine {
      for side: CGFloat in [-1, 1] {
        let s = CGMutablePath()
        s.move(to: CGPoint(x: c.x + side * 0.60 * r, y: top))
        s.addLine(to: CGPoint(x: c.x + side * 0.60 * r, y: top - 0.16 * r))
        s.addLine(to: CGPoint(x: c.x + side * 0.50 * r, y: c.y + 0.66 * r))
        s.addLine(to: CGPoint(x: c.x + side * 0.50 * r, y: c.y + 0.58 * r))
        ctx.addPath(s)
        ctx.setStrokeColor(NSColor.black.withAlphaComponent(0.55).cgColor)
        ctx.setLineWidth(max(1, r * 0.020))
        ctx.strokePath()
        ctx.addPath(s)
        ctx.setStrokeColor(seam.withAlphaComponent(0.24).cgColor)
        ctx.setLineWidth(max(1, r * 0.010))
        ctx.strokePath()
      }
    }

    let visorRect = CGRect(x: c.x - 0.66 * r, y: c.y + 0.27 * r, width: 1.32 * r, height: 0.32 * r)
    let visorPath = CGPath(
      roundedRect: visorRect, cornerWidth: visorRect.height / 2, cornerHeight: visorRect.height / 2,
      transform: nil
    )
    ctx.addPath(visorPath)
    ctx.setFillColor(visor.cgColor)
    ctx.fillPath()
    ctx.saveGState()
    ctx.addPath(visorPath)
    ctx.clip()
    if let deck = CGGradient(
      colorsSpace: CGColorSpaceCreateDeviceRGB(),
      colors: [NSColor.black.withAlphaComponent(0.85).cgColor, NSColor.black.withAlphaComponent(0).cgColor] as CFArray,
      locations: [0, 1]
    ) {
      ctx.drawLinearGradient(
        deck,
        start: CGPoint(x: c.x, y: visorRect.maxY),
        end: CGPoint(x: c.x, y: visorRect.maxY - 0.14 * r),
        options: []
      )
    }
    ctx.move(to: CGPoint(x: visorRect.minX, y: visorRect.minY + 0.020 * r))
    ctx.addLine(to: CGPoint(x: visorRect.maxX, y: visorRect.minY + 0.020 * r))
    ctx.setStrokeColor(seam.withAlphaComponent(0.40).cgColor)
    ctx.setLineWidth(max(1, r * 0.014))
    ctx.strokePath()
    ctx.restoreGState()
    ctx.addPath(visorPath)
    ctx.setStrokeColor(NSColor.black.withAlphaComponent(0.85).cgColor)
    ctx.setLineWidth(max(1, r * 0.030))
    ctx.strokePath()

    let eyeY = visorRect.midY
    let eyeDx = r * 0.30
    let eyeLen = r * (0.20 + 0.08 * speech)
    let eyeThick = max(1.5, r * (0.058 + 0.020 * speech))
    let scan = 0.5 + 0.5 * sin(ph * 2 * .pi)
    for side: CGFloat in [-1, 1] {
      let share: CGFloat = state == "thinking" ? (side < 0 ? 0.35 + 0.65 * scan : 0.35 + 0.65 * (1 - scan)) : 1
      let eyeLit = min(1, lit * share)
      let ex = c.x + side * eyeDx
      radialGlow(
        ctx, c: CGPoint(x: ex, y: eyeY), r: r * (0.20 + 0.10 * eyeLit),
        color: accent, alpha: min(1, (0.20 + 0.46 * eyeLit) * (0.6 + 0.6 * glowParam))
      )
      ctx.saveGState()
      ctx.translateBy(x: ex, y: eyeY)
      ctx.rotate(by: side * cantDeg * .pi / 180)
      let barRect = CGRect(x: -eyeLen / 2, y: -eyeThick / 2, width: eyeLen, height: eyeThick)
      let barPath = CGPath(
        roundedRect: barRect, cornerWidth: eyeThick / 2, cornerHeight: eyeThick / 2, transform: nil
      )
      ctx.addPath(barPath)
      ctx.setFillColor(accent.withAlphaComponent(min(1, 0.62 + 0.38 * eyeLit)).cgColor)
      ctx.fillPath()
      let coreRect = barRect.insetBy(dx: eyeThick * 0.55, dy: eyeThick * 0.28)
      if coreRect.width > 0.5 {
        let corePath = CGPath(
          roundedRect: coreRect, cornerWidth: coreRect.height / 2, cornerHeight: coreRect.height / 2,
          transform: nil
        )
        ctx.addPath(corePath)
        ctx.setFillColor(look.ink.withAlphaComponent(min(1, 0.30 + 0.65 * eyeLit)).cgColor)
        ctx.fillPath()
      }
      ctx.restoreGState()
    }

    let chin = CGMutablePath()
    chin.move(to: CGPoint(x: c.x - wingIn * 0.98, y: wingY))
    chin.addQuadCurve(
      to: CGPoint(x: c.x + wingIn * 0.98, y: wingY),
      control: CGPoint(x: c.x, y: chinControlY)
    )
    ctx.addPath(chin)
    ctx.setStrokeColor(accent.withAlphaComponent(min(1, 0.42 + 0.55 * lit)).cgColor)
    ctx.setLineWidth(max(1.4, r * (0.040 + 0.015 * lit)))
    ctx.setLineCap(.round)
    ctx.strokePath()
    ctx.setLineCap(.butt)
  }
}
