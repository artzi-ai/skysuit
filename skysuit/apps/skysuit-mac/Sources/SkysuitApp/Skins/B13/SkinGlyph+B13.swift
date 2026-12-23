import AppKit
import Foundation

extension SkinGlyph {
  static func drawCRT(
    _ ctx: CGContext, c: CGPoint, r: CGFloat, look: SkinLook, state: String,
    level lvl: CGFloat, phase ph: CGFloat
  ) {
    let glowColor = look.ink(for: state)
    let screenColor = paletteColor(look, "screen", look.surface)
    let casing = paletteColor(look, "casing", NSColor(srgbRed: 0.78, green: 0.75, blue: 0.68, alpha: 1))
    let casingLight = paletteColor(look, "casing-light", NSColor(srgbRed: 0.93, green: 0.90, blue: 0.83, alpha: 1))
    let casingDark = paletteColor(look, "casing-dark", NSColor(srgbRed: 0.45, green: 0.43, blue: 0.37, alpha: 1))
    let ledColor = paletteColor(look, "led", look.accent)
    let glow = CGFloat(look.behaviourParam("crt-face", "glow") ?? 0.65)
    let scanlines = max(1, Int(look.behaviourParam("crt-face", "scanlines") ?? 4))
    let fine = r >= 24

    let body = CGRect(x: c.x - r * 0.84, y: c.y - r * 0.70, width: r * 1.68, height: r * 1.42)
    let bodyPath = CGPath(roundedRect: body, cornerWidth: r * 0.16, cornerHeight: r * 0.16, transform: nil)
    ctx.addPath(bodyPath)
    ctx.setFillColor(casing.cgColor)
    ctx.fillPath()
    let bevel = body.insetBy(dx: r * 0.05, dy: r * 0.05)
    ctx.addPath(CGPath(roundedRect: bevel, cornerWidth: r * 0.12, cornerHeight: r * 0.12, transform: nil))
    ctx.setStrokeColor(casingLight.withAlphaComponent(0.85).cgColor)
    ctx.setLineWidth(max(1, r * 0.045))
    ctx.strokePath()
    ctx.addPath(bodyPath)
    ctx.setStrokeColor(casingDark.withAlphaComponent(0.9).cgColor)
    ctx.setLineWidth(max(1, r * 0.05))
    ctx.strokePath()

    let screen = CGRect(x: c.x - r * 0.66, y: c.y - r * 0.56, width: r * 1.32, height: r * 0.94)
    let screenPath = CGPath(roundedRect: screen, cornerWidth: r * 0.12, cornerHeight: r * 0.12, transform: nil)
    ctx.addPath(screenPath)
    ctx.setFillColor(screenColor.cgColor)
    ctx.fillPath()

    let lit: CGFloat
    switch state {
    case "listening": lit = 0.50 + 0.50 * lvl
    case "acting": lit = 0.95
    case "thinking": lit = 0.62
    default: lit = 0.34
    }

    ctx.saveGState()
    ctx.addPath(screenPath)
    ctx.clip()
    radialGlow(
      ctx, c: CGPoint(x: c.x, y: c.y + r * 0.02), r: screen.width * 0.62,
      color: glowColor, alpha: min(1, (0.16 + 0.34 * lit) * (0.6 + 0.8 * glow))
    )
    let lineW = max(1, r * 0.028)
    for i in 1...scanlines {
      let y = screen.minY + screen.height * CGFloat(i) / CGFloat(scanlines + 1)
      ctx.move(to: CGPoint(x: screen.minX, y: y))
      ctx.addLine(to: CGPoint(x: screen.maxX, y: y))
    }
    ctx.setStrokeColor(NSColor.black.withAlphaComponent(0.28).cgColor)
    ctx.setLineWidth(lineW)
    ctx.strokePath()

    let eyeY = c.y + r * 0.10
    let eyeDx = r * 0.27
    let blinkBase = max(0, sin(ph * 2 * .pi))
    var blink = blinkBase
    for _ in 0..<7 { blink *= blinkBase }
    let eyeOpen: CGFloat = 1 - 0.82 * blink
    let eyeRx = r * (state == "listening" ? 0.115 + 0.025 * lvl : 0.115)
    let eyeRy = r * (state == "listening" ? 0.145 + 0.035 * lvl : 0.145) * eyeOpen
    for side: CGFloat in [-1, 1] {
      let ex = c.x + side * eyeDx
      radialGlow(ctx, c: CGPoint(x: ex, y: eyeY), r: r * 0.30, color: glowColor, alpha: min(1, 0.22 + 0.28 * lit))
      ctx.setFillColor(glowColor.withAlphaComponent(min(1, 0.62 + 0.38 * lit)).cgColor)
      ctx.fillEllipse(in: CGRect(x: ex - eyeRx, y: eyeY - eyeRy, width: eyeRx * 2, height: eyeRy * 2))
      ctx.setFillColor(NSColor.white.withAlphaComponent(min(1, 0.35 + 0.45 * lit)).cgColor)
      ctx.fillEllipse(in: CGRect(x: ex - eyeRx * 0.38, y: eyeY + eyeRy * 0.12, width: eyeRx * 0.5, height: eyeRx * 0.5))
      if fine && lit > 0.5 {
        ctx.setFillColor(ledColor.withAlphaComponent(min(1, 0.30 + 0.35 * lit)).cgColor)
        ctx.fillEllipse(in: CGRect(x: ex - r * 0.06, y: eyeY - r * 0.31, width: r * 0.12, height: r * 0.06))
      }
    }

    let mouthY = screen.minY + screen.height * 0.30
    switch state {
    case "listening":
      waveBars(ctx, c: CGPoint(x: c.x, y: mouthY), r: r * 0.42, color: glowColor, level: lvl, phase: ph)
    case "thinking":
      spinArc(ctx, c: CGPoint(x: c.x, y: mouthY), r: r * 0.16, width: max(1.4, r * 0.06), color: glowColor, phase: ph)
    case "acting":
      ctx.move(to: CGPoint(x: c.x - r * 0.13, y: mouthY))
      ctx.addLine(to: CGPoint(x: c.x + r * 0.13, y: mouthY))
      ctx.setStrokeColor(glowColor.withAlphaComponent(0.9).cgColor)
      ctx.setLineWidth(max(1.2, r * 0.05))
      ctx.setLineCap(.round)
      ctx.strokePath()
      ctx.setLineCap(.butt)
    default:
      let dim: CGFloat = (state == "paused" || state == "stopped") ? 0.45 : 0.70
      ctx.setStrokeColor(glowColor.withAlphaComponent(dim).cgColor)
      ctx.setLineWidth(max(1.1, r * 0.045))
      ctx.setLineCap(.round)
      ctx.addArc(center: CGPoint(x: c.x, y: mouthY + r * 0.12), radius: r * 0.20, startAngle: .pi * 1.18, endAngle: .pi * 1.82, clockwise: false)
      ctx.strokePath()
      ctx.setLineCap(.butt)
    }
    ctx.restoreGState()

    let ledLit: CGFloat
    switch state {
    case "listening": ledLit = 0.55 + 0.45 * lvl
    case "acting", "thinking": ledLit = 0.9
    default: ledLit = 0.35
    }
    let ledC = CGPoint(x: body.maxX - r * 0.20, y: body.minY + r * 0.155)
    radialGlow(ctx, c: ledC, r: r * 0.20, color: ledColor, alpha: 0.30 + 0.55 * ledLit)
    fillCircle(ctx, c: ledC, r: r * 0.062, color: ledColor.withAlphaComponent(0.45 + 0.55 * ledLit))
    if fine {
      let gx = body.minX + r * 0.16
      let gy = body.minY + r * 0.155
      for i in 0..<3 {
        let slot = CGRect(x: gx + CGFloat(i) * r * 0.085, y: gy - r * 0.03, width: r * 0.055, height: r * 0.06)
        ctx.addPath(CGPath(roundedRect: slot, cornerWidth: r * 0.02, cornerHeight: r * 0.02, transform: nil))
        ctx.setFillColor(casingDark.withAlphaComponent(0.85).cgColor)
        ctx.fillPath()
      }
    }
  }
}
