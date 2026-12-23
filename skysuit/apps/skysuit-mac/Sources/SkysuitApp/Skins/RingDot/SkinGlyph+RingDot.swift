import AppKit
import Foundation

extension SkinGlyph {
  static func drawRingDot(
    _ ctx: CGContext, c: CGPoint, r: CGFloat, look: SkinLook, state: String, level lvl: CGFloat, phase ph: CGFloat
  ) {
    let bar = look.lookValue("bar", in: state) ?? "dot"
    let accent = look.accent
    let ringR = r * 0.76
    let stroke = CGFloat(look.behaviourParam("ring-dot", "stroke") ?? 1.5)
    let w = max(1.1, r * 0.10) * (stroke / 1.5)

    let ringColor: NSColor
    switch state {
    case "listening", "acting": ringColor = accent
    case "thinking": ringColor = accent.withAlphaComponent(0.75)
    default: ringColor = look.inkDim
    }
    strokeCircle(ctx, c: c, r: ringR, width: w, color: ringColor)

    switch bar {
    case "wave":
      waveBars(ctx, c: c, r: ringR * 0.74, color: accent, level: lvl, phase: ph)
    case "spinner", "spin":
      spinArc(ctx, c: c, r: ringR * 0.70, width: w * 1.3, color: accent, phase: ph)
      fillCircle(ctx, c: c, r: ringR * 0.20, color: accent)
    case "reticle":
      reticleTicks(ctx, c: c, ringR: ringR, width: w, color: accent)
      fillCircle(ctx, c: c, r: ringR * 0.24, color: accent)
    case "lens":
      fillCircle(ctx, c: c, r: ringR * 0.66, color: look.surface)
      radialGlow(ctx, c: c, r: ringR * 0.60, color: accent, alpha: 0.65 + 0.3 * lvl)
      fillCircle(ctx, c: c, r: ringR * 0.20, color: accent)
    case "pulse":
      strokeCircle(ctx, c: c, r: ringR * (0.72 + 0.20 * lvl + 0.08 * sin(ph * 2 * .pi)), width: w, color: accent.withAlphaComponent(0.6))
      fillCircle(ctx, c: c, r: ringR * (0.26 + 0.20 * lvl), color: accent)
    default:
      let pulse = state == "listening" ? (0.20 + 0.22 * lvl) : 0.24
      fillCircle(ctx, c: c, r: ringR * pulse, color: state == "listening" ? accent : look.ink(for: state))
    }
  }
}
