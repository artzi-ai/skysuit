import AppKit
import Foundation

extension SkinGlyph {
  static func drawCylon(
    _ ctx: CGContext, c: CGPoint, r: CGFloat, look: SkinLook, state: String, level lvl: CGFloat, phase ph: CGFloat
  ) {
    let accent = look.accent
    let sweep = CGFloat(look.behaviourParam("cylon-eye", "sweep") ?? 1)
    let flicker = 0.5 + 0.5 * sin(ph * 2 * .pi)
    let speech: CGFloat = state == "listening" ? SkinGlyph.speechEnvelope(lvl) : 0

    let headR = r * 0.96
    fillCircle(ctx, c: c, r: headR, color: look.surface)
    strokeCircle(ctx, c: c, r: headR, width: max(1, r * 0.04), color: NSColor.black.withAlphaComponent(0.55))
    ctx.saveGState()
    ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.10).cgColor)
    ctx.setLineWidth(max(1, r * 0.028))
    ctx.addArc(center: c, radius: headR * 0.93, startAngle: .pi * 0.22, endAngle: .pi * 0.78, clockwise: false)
    ctx.strokePath()
    ctx.restoreGState()

    let bandW = r * 1.50, bandH = r * 0.44
    let band = CGRect(x: c.x - bandW / 2, y: c.y - bandH / 2, width: bandW, height: bandH)
    let bandPath = CGPath(roundedRect: band, cornerWidth: bandH * 0.42, cornerHeight: bandH * 0.42, transform: nil)
    ctx.saveGState()
    ctx.addPath(bandPath)
    ctx.setFillColor(NSColor.black.withAlphaComponent(0.92).cgColor)
    ctx.fillPath()
    ctx.addPath(bandPath)
    ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.14).cgColor)
    ctx.setLineWidth(max(1, r * 0.025))
    ctx.strokePath()
    ctx.restoreGState()

    let slit = band.insetBy(dx: bandH * 0.26, dy: bandH * 0.20)
    let slitPath = CGPath(roundedRect: slit, cornerWidth: slit.height * 0.45, cornerHeight: slit.height * 0.45, transform: nil)

    let lit: CGFloat
    switch state {
    case "listening": lit = 0.70 + 0.30 * speech
    case "acting": lit = 1.0
    case "thinking": lit = 0.58
    default: lit = 0.50 + 0.08 * flicker
    }

    ctx.saveGState()
    ctx.addPath(slitPath)
    ctx.clip()

    ctx.setFillColor(accent.withAlphaComponent(0.05 + 0.07 * lit).cgColor)
    ctx.fill(slit)

    let travel = 0.5 + 0.5 * sin(ph * 2 * .pi * sweep)
    let barX = slit.minX + slit.width * (0.08 + 0.84 * travel)
    let barW = max(1.5, slit.height * (0.34 + 0.26 * speech))
    let glowW = slit.height * (1.5 + 1.4 * speech)
    if let grad = CGGradient(
      colorsSpace: CGColorSpaceCreateDeviceRGB(),
      colors: [
        accent.withAlphaComponent(0).cgColor,
        accent.withAlphaComponent(min(1, 0.42 * lit + 0.30 * speech)).cgColor,
        accent.withAlphaComponent(0).cgColor,
      ] as CFArray,
      locations: [0, 0.5, 1]
    ) {
      ctx.drawLinearGradient(
        grad,
        start: CGPoint(x: barX - glowW, y: c.y),
        end: CGPoint(x: barX + glowW, y: c.y),
        options: []
      )
    }

    let barRect = CGRect(x: barX - barW / 2, y: slit.midY - slit.height * 0.36, width: barW, height: slit.height * 0.72)
    let barPath = CGPath(roundedRect: barRect, cornerWidth: barW / 2, cornerHeight: barW / 2, transform: nil)
    ctx.addPath(barPath)
    ctx.setFillColor(accent.withAlphaComponent(min(1, 0.72 + 0.28 * lit)).cgColor)
    ctx.fillPath()
    let coreRect = barRect.insetBy(dx: barW * 0.26, dy: slit.height * 0.16)
    let corePath = CGPath(roundedRect: coreRect, cornerWidth: coreRect.width / 2, cornerHeight: coreRect.width / 2, transform: nil)
    ctx.addPath(corePath)
    ctx.setFillColor(NSColor.white.withAlphaComponent(0.32 + 0.48 * lit).cgColor)
    ctx.fillPath()
    ctx.restoreGState()

    if speech > 0.03 {
      ctx.saveGState()
      ctx.addPath(bandPath)
      ctx.setStrokeColor(accent.withAlphaComponent(0.45 * speech).cgColor)
      ctx.setLineWidth(max(1, r * 0.10 * speech))
      ctx.strokePath()
      ctx.restoreGState()
    }

    if state == "thinking" {
      spinArc(ctx, c: c, r: r * 0.82, width: max(1.4, r * 0.07), color: accent.withAlphaComponent(0.75), phase: ph)
    }
  }
}
