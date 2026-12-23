import AppKit
import Foundation

extension SkinGlyph {
  static func drawLens(
    _ ctx: CGContext, c: CGPoint, r: CGFloat, look: SkinLook, state: String,
    level lvl: CGFloat, phase ph: CGFloat, focus fc: CGFloat, muted: Bool = false
  ) {
    let accent = look.accent
    let ringAccent = muted ? look.mutedRing : accent
    let glow = CGFloat(look.behaviourParam("lens-glow", "glow") ?? 0.6)
    let flicker = 0.5 + 0.5 * sin(ph * 2 * .pi)

    let speech: CGFloat = SkinGlyph.speechEnvelope(lvl)

    let lit: CGFloat
    switch state {
    case "listening": lit = 0.62 + 0.38 * speech + 0.08 * flicker
    case "acting": lit = 0.95
    case "thinking": lit = 0.55
    default: lit = 0.42 + 0.08 * flicker
    }

    let glassR = r * (0.76 + 0.12 * fc)
    fillCircle(ctx, c: c, r: glassR, color: look.surface)
    ctx.saveGState()
    ctx.addEllipse(in: CGRect(x: c.x - glassR, y: c.y - glassR, width: glassR * 2, height: glassR * 2))
    ctx.clip()
    if let grad = CGGradient(
      colorsSpace: CGColorSpaceCreateDeviceRGB(),
      colors: [NSColor.white.withAlphaComponent(0.16).cgColor, NSColor.white.withAlphaComponent(0).cgColor] as CFArray,
      locations: [0, 1]
    ) {
      ctx.drawLinearGradient(
        grad,
        start: CGPoint(x: c.x, y: c.y + glassR),
        end: CGPoint(x: c.x, y: c.y - glassR * 0.15),
        options: []
      )
    }
    ctx.restoreGState()
    strokeCircle(ctx, c: c, r: glassR * 0.977, width: max(1, r * 0.05), color: NSColor.black.withAlphaComponent(0.55))
    ctx.saveGState()
    ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.22).cgColor)
    ctx.setLineWidth(max(1, r * 0.02))
    ctx.addArc(center: c, radius: glassR * 0.982, startAngle: .pi * 0.42, endAngle: .pi * 0.95, clockwise: false)
    ctx.strokePath()
    ctx.restoreGState()

    let ringR = r * 0.88
    let ringW = max(1.1, r * 0.04)
    let restAlpha: CGFloat
    if muted {
      restAlpha = 0.62
    } else {
      switch state {
      case "listening": restAlpha = 0.50
      case "acting": restAlpha = 0.72
      case "thinking": restAlpha = 0.56
      default: restAlpha = 0.42
      }
    }
    let ringAlpha = restAlpha + (1 - restAlpha) * speech
    let swell = 1 + 0.10 * speech
    let width = ringW
    let ring = min(r * 1.00, ringR * swell)
    let waveAmp = r * 0.20 * speech
    let hot = ringAccent.blended(withFraction: 0.30 * speech, of: .white) ?? ringAccent
    let ringColor = hot.withAlphaComponent(min(1, ringAlpha))
    if speech > 0.03 {
      strokeCircle(ctx, c: c, r: ring, width: max(1, ringW * (1 + 2.4 * speech)), color: ringAccent.withAlphaComponent(0.32 * speech))
      let echoR = min(r * 1.18, ring * (1 + 0.12 * speech))
      strokeCircle(ctx, c: c, r: echoR, width: max(1.2, ringW * 0.45), color: hot.withAlphaComponent(0.62 * speech))
      strokeWaveRing(ctx, c: c, r: ring, width: width, color: ringColor, amount: waveAmp, phase: ph)
    } else {
      strokeCircle(ctx, c: c, r: ring, width: width, color: ringColor)
    }

    let glowScale = 0.21 + 0.30 * lit + 0.42 * speech + 0.30 * fc
    let glowR = min(r * 0.90, r * glowScale)
    let glowAlpha = min(1, (0.30 + 0.50 * lit + 0.45 * speech) * (0.90 + 0.10 * flicker) * (0.70 + 0.50 * glow) * (0.55 + 0.90 * fc))
    radialGlow(ctx, c: c, r: glowR, color: accent, alpha: min(1, glowAlpha))

    let coreR = max(1.2, r * (0.07 + 0.09 * speech + 0.02 * flicker + 0.16 * fc))
    fillCircle(ctx, c: c, r: coreR, color: accent.withAlphaComponent(min(1, 0.75 + 0.25 * lit)))
    let heartR = min(r * 0.075, coreR * 0.45)
    fillCircle(ctx, c: c, r: heartR, color: NSColor.white.withAlphaComponent(min(1, 0.30 + 0.5 * lit)))

    let frontR = r * (0.30 + 0.40 * fc)
    let focusRingR = r * (0.36 + 0.40 * fc)
    strokeCircle(ctx, c: c, r: frontR, width: max(1, r * 0.02), color: NSColor.white.withAlphaComponent(0.08 + 0.16 * fc))
    ctx.saveGState()
    ctx.setStrokeColor(accent.withAlphaComponent(0.20 + 0.55 * fc).cgColor)
    ctx.setLineWidth(max(1, r * (0.018 + 0.014 * fc)))
    ctx.addArc(center: c, radius: focusRingR, startAngle: 0, endAngle: 2 * .pi, clockwise: false)
    ctx.strokePath()
    ctx.restoreGState()

    let tight = 1 - 0.45 * fc
    let hx = c.x - r * 0.34, hy = c.y + r * 0.37
    ctx.saveGState()
    ctx.translateBy(x: hx, y: hy)
    ctx.rotate(by: -0.55)
    ctx.scaleBy(x: r * 0.34 * tight, y: r * 0.17 * tight)
    if let grad = CGGradient(
      colorsSpace: CGColorSpaceCreateDeviceRGB(),
      colors: [
        NSColor.white.withAlphaComponent(0.50 + 0.22 * fc).cgColor,
        NSColor.white.withAlphaComponent(0.16).cgColor,
        NSColor.white.withAlphaComponent(0).cgColor,
      ] as CFArray,
      locations: [0, 0.5, 1]
    ) {
      ctx.drawRadialGradient(grad, startCenter: .zero, startRadius: 0, endCenter: .zero, endRadius: 1, options: [])
    }
    ctx.restoreGState()
    fillCircle(ctx, c: CGPoint(x: c.x - r * 0.43, y: c.y + r * 0.45), r: r * (0.062 - 0.014 * fc), color: NSColor.white.withAlphaComponent(0.90 + 0.08 * fc))
    ctx.saveGState()
    ctx.setStrokeColor(accent.withAlphaComponent(0.20 + 0.10 * fc).cgColor)
    ctx.setLineWidth(max(1, r * 0.03))
    ctx.addArc(center: c, radius: glassR * 0.93, startAngle: -.pi * 0.12, endAngle: .pi * 0.35, clockwise: false)
    ctx.strokePath()
    ctx.restoreGState()

    let flareHalf = r * (0.20 + 0.52 * fc)
    let flareThick = max(1, r * (0.030 + 0.045 * fc))
    let flareAlpha = (0.22 + 0.60 * fc) * (0.82 + 0.18 * lit)
    let flareTint = NSColor.white.blended(withFraction: 0.45, of: accent) ?? accent
    lensFlareRay(ctx, c: c, halfLen: flareHalf, thick: flareThick, angle: -0.55, color: flareTint, alpha: flareAlpha)
    lensFlareRay(ctx, c: c, halfLen: flareHalf * 0.58, thick: flareThick * 0.85, angle: -0.55 + .pi / 2, color: flareTint, alpha: flareAlpha * 0.80)

    if state == "thinking" {
      spinArc(ctx, c: c, r: ringR * 0.74, width: max(1.4, r * 0.09), color: accent, phase: ph)
    }
  }
}
