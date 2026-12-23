import AppKit
import Foundation

extension SkinGlyph {
  static func drawReticle(
    _ ctx: CGContext, c: CGPoint, r: CGFloat, look: SkinLook, state: String, level lvl: CGFloat, phase ph: CGFloat
  ) {
    let bar = look.lookValue("bar", in: state) ?? "dot"
    let accent = look.accent
    let ink = look.ink(for: state)
    let ringR = r * 0.72
    let w = max(1.1, r * 0.10)
    let ringColor: NSColor = (state == "idle" || state == "thinking") ? ink.withAlphaComponent(0.85) : accent
    strokeCircle(ctx, c: c, r: ringR, width: w, color: ringColor)
    reticleTicks(ctx, c: c, ringR: ringR, width: w, color: ringColor)

    switch bar {
    case "wave":
      waveBars(ctx, c: c, r: ringR * 0.72, color: accent, level: lvl, phase: ph)
    case "spinner", "spin":
      spinArc(ctx, c: c, r: ringR * 0.66, width: w * 1.3, color: accent, phase: ph)
    case "lens":
      radialGlow(ctx, c: c, r: ringR * 0.70, color: accent, alpha: 0.65 + 0.3 * lvl)
      fillCircle(ctx, c: c, r: ringR * 0.22, color: accent)
    case "box":
      roundedBox(ctx, c: c, r: ringR * 0.62, color: accent, strokeWidth: w)
    default:
      let dotR = state == "listening" ? ringR * (0.20 + 0.20 * lvl) : ringR * 0.22
      fillCircle(ctx, c: c, r: dotR, color: (state == "listening" || state == "acting") ? accent : ink)
    }
  }
}
