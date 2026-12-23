import AppKit
import Foundation

extension SkinGlyph {
  static func drawSpark(
    _ ctx: CGContext, c: CGPoint, r: CGFloat, look: SkinLook, state: String, level lvl: CGFloat, phase ph: CGFloat
  ) {
    let accent = look.accent
    let glow = CGFloat(look.behaviourParam("spark-face", "glow") ?? 0.55)
    let spokes = max(3, min(8, Int(look.behaviourParam("spark-face", "spokes") ?? 4)))
    let pulse = 0.5 + 0.5 * sin(ph * 2 * .pi)
    let ringR = r * (0.70 + 0.08 * lvl + 0.02 * pulse)
    let w = max(1.1, r * 0.085)

    radialGlow(ctx, c: c, r: ringR * 0.92, color: accent,
               alpha: glow * (0.35 + 0.45 * lvl + (state == "acting" ? 0.25 : 0)))

    let ringColor: NSColor
    switch state {
    case "listening", "acting": ringColor = accent
    case "thinking": ringColor = accent.withAlphaComponent(0.75)
    default: ringColor = look.inkDim
    }
    if state == "thinking" {
      spinArc(ctx, c: c, r: ringR, width: w, color: accent, phase: ph)
    } else {
      strokeCircle(ctx, c: c, r: ringR, width: w, color: ringColor)
    }
    if state == "acting" { reticleTicks(ctx, c: c, ringR: ringR, width: w, color: accent) }

    let sparkR: CGFloat
    switch state {
    case "acting": sparkR = r * 0.50
    case "listening": sparkR = r * (0.34 + 0.14 * lvl)
    case "thinking": sparkR = r * 0.30
    default: sparkR = r * 0.38
    }
    let inner = sparkR * 0.30
    let turn: CGFloat = (state == "thinking" ? ph * 2 * .pi * 2 : ph * 2 * .pi * 0.5)
    let path = CGMutablePath()
    for i in 0..<(spokes * 2) {
      let a = turn + CGFloat(i) * .pi / CGFloat(spokes)
      let rad: CGFloat = i % 2 == 0 ? sparkR : inner
      let p = CGPoint(x: c.x + cos(a) * rad, y: c.y + sin(a) * rad)
      if i == 0 { path.move(to: p) } else { path.addLine(to: p) }
    }
    path.closeSubpath()
    ctx.addPath(path)
    ctx.setFillColor(accent.withAlphaComponent(0.85 + 0.15 * (state == "acting" ? 1 : lvl)).cgColor)
    ctx.fillPath()
    fillCircle(ctx, c: c, r: max(1, r * 0.09), color: look.ink)
  }
}
