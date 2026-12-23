import AppKit
import Foundation

extension SkinGlyph {
  static func drawTeLcd(
    _ ctx: CGContext, c: CGPoint, r: CGFloat, look: SkinLook, state: String,
    level lvl: CGFloat, phase ph: CGFloat
  ) {
    let body = teBody(c, r)
    let shell = paletteColor(look, "shell", NSColor(srgbRed: 0.886, green: 0.875, blue: 0.847, alpha: 1))
    let shellHi = paletteColor(look, "shell-hi", NSColor(srgbRed: 0.96, green: 0.95, blue: 0.93, alpha: 1))
    let shellDark = paletteColor(look, "shell-dark", NSColor(srgbRed: 0.67, green: 0.65, blue: 0.61, alpha: 1))
    let bezel = paletteColor(look, "bezel", NSColor(srgbRed: 0.137, green: 0.133, blue: 0.125, alpha: 1))
    let screen = paletteColor(look, "screen", NSColor(srgbRed: 0.086, green: 0.082, blue: 0.075, alpha: 1))
    let unlit = paletteColor(look, "unlit", NSColor(srgbRed: 0.22, green: 0.20, blue: 0.175, alpha: 1))
    let accent = look.accent
    let ink = look.ink
    let screw = paletteColor(look, "screw", NSColor(srgbRed: 0.208, green: 0.2, blue: 0.184, alpha: 1))
    let key = paletteColor(look, "key", NSColor(srgbRed: 0.933, green: 0.365, blue: 0.141, alpha: 1))
    let glow = CGFloat(look.behaviourParam("te-lcd", "glow") ?? 0.7)
    let fine = r >= 30
    let flicker = 0.5 + 0.5 * sin(ph * 2 * .pi)
    let speech: CGFloat = state == "listening" ? SkinGlyph.speechEnvelope(lvl) : 0

    let rad = body.height * 0.07
    let bodyPath = CGPath(roundedRect: body, cornerWidth: rad, cornerHeight: rad, transform: nil)
    ctx.saveGState()
    ctx.addPath(bodyPath)
    ctx.setFillColor(shell.cgColor)
    ctx.fillPath()
    ctx.addPath(bodyPath)
    ctx.clip()
    if let g = CGGradient(
      colorsSpace: CGColorSpaceCreateDeviceRGB(),
      colors: [
        shellHi.withAlphaComponent(0.60).cgColor,
        shell.withAlphaComponent(0).cgColor,
        shellDark.withAlphaComponent(0.40).cgColor,
      ] as CFArray,
      locations: [0, 0.45, 1]
    ) {
      ctx.drawLinearGradient(
        g, start: CGPoint(x: body.midX, y: body.maxY), end: CGPoint(x: body.midX, y: body.minY), options: []
      )
    }
    ctx.restoreGState()
    ctx.addPath(bodyPath)
    ctx.setStrokeColor(shellDark.withAlphaComponent(0.9).cgColor)
    ctx.setLineWidth(max(1, r * 0.012))
    ctx.strokePath()

    if fine { teScrews(ctx, body: body, r: r, head: screw, pin: shellDark) }

    let scr = CGRect(
      x: body.minX + 0.04 * body.width, y: body.minY + 0.12 * body.height,
      width: 0.78 * body.width, height: 0.76 * body.height
    )
    let scrRad = body.height * 0.06
    ctx.addPath(CGPath(
      roundedRect: scr.insetBy(dx: -r * 0.012, dy: -r * 0.012),
      cornerWidth: scrRad * 1.5, cornerHeight: scrRad * 1.5, transform: nil
    ))
    ctx.setFillColor(bezel.cgColor)
    ctx.fillPath()
    ctx.addPath(CGPath(roundedRect: scr, cornerWidth: scrRad, cornerHeight: scrRad, transform: nil))
    ctx.setFillColor(screen.cgColor)
    ctx.fillPath()

    let cols = max(8, Int(look.behaviourParam("te-lcd", "cols") ?? 42))
    let rows = max(4, Int(look.behaviourParam("te-lcd", "rows") ?? 14))
    let pitch = min(scr.width / CGFloat(cols), scr.height / CGFloat(rows))
    let ox = scr.midX - pitch * CGFloat(cols) / 2
    let oy = scr.midY - pitch * CGFloat(rows) / 2
    if r >= 20 {
      for row in 0..<rows {
        for col in 0..<cols {
          fillCircle(
            ctx, c: CGPoint(x: ox + (CGFloat(col) + 0.5) * pitch, y: oy + (CGFloat(row) + 0.5) * pitch),
            r: pitch * 0.20, color: unlit
          )
        }
      }
    }

    var dots = [Int: CGFloat]()
    func put(_ col: Int, _ row: Int, _ a: CGFloat) {
      guard col >= 0, col < cols, row >= 0, row < rows, a > 0.01 else { return }
      let k = row * cols + col
      dots[k] = max(dots[k] ?? 0, a)
    }
    let cx = CGFloat(cols - 1) / 2
    let cy = rows / 2
    switch state {
    case "listening":
      let bars = 13
      for i in 0..<bars {
        let col = Int((cx + CGFloat(i - bars / 2) * 3).rounded())
        let d = CGFloat(i - bars / 2) / CGFloat(bars / 2)
        let bell = 0.35 + 0.65 * abs(cos(d * 2.1))
        let wob = 0.62 + 0.38 * cos(ph * 2 * .pi + CGFloat(i) * 0.85)
        let amp = (0.45 + 0.85 * speech) * bell * wob
        let h = min(rows / 2 - 1, max(0, Int((amp * 5.4).rounded())))
        if h >= 1 {
          for k in -h...h { put(col, cy + k, k == 0 ? 1.0 : 0.85) }
        } else {
          put(col, cy, 0.55)
        }
      }
    case "thinking":
      let ringR: CGFloat = 5.0
      let head = ph * 2 * .pi
      for k in 0..<12 {
        let ang = 2 * .pi * CGFloat(k) / 12
        let col = Int((cx + ringR * cos(ang)).rounded())
        let row = Int((CGFloat(cy) + ringR * sin(ang)).rounded())
        let rel = cos(ang - head)
        put(col, row, rel >= 0 ? 0.55 + 0.45 * rel : 0.40)
      }
    case "acting":
      let x0 = 9, x1 = cols - 10, y0 = cy - 5, y1 = cy + 4
      func bracket(_ x: Int, _ y: Int, _ dx: Int, _ dy: Int) {
        for k in 0..<5 { put(x + dx * k, y, 1.0); put(x, y + dy * k, 1.0) }
      }
      bracket(x0, y1, 1, -1)
      bracket(x1, y1, -1, -1)
      bracket(x0, y0, 1, 1)
      bracket(x1, y0, -1, 1)
      let m = cols / 2 - 1
      put(m, cy, 1.0); put(m + 1, cy, 1.0); put(m, cy + 1, 1.0); put(m + 1, cy + 1, 1.0)
      put(m, cy + 3, 0.9); put(m + 1, cy + 3, 0.9); put(m, cy - 3, 0.9); put(m + 1, cy - 3, 0.9)
      put(x0 + 4, cy, 0.9); put(x0 + 4, cy + 1, 0.9); put(x1 - 4, cy, 0.9); put(x1 - 4, cy + 1, 0.9)
    default:
      let blinkBase = max(0, -sin(ph * 2 * .pi))
      var blink = blinkBase
      for _ in 0..<7 { blink *= blinkBase }
      let open = blink < 0.6
      let eyes = [Int((cx - 8.5).rounded()), Int((cx + 8.5).rounded())]
      for ec in eyes {
        if open {
          put(ec, cy + 2, 1)
          for k in -1...1 { put(ec + k, cy + 1, 1) }
          for k in -2...2 { put(ec + k, cy, 1) }
          for k in -1...1 { put(ec + k, cy - 1, 1) }
          put(ec, cy - 2, 1)
        } else {
          for k in -2...2 { put(ec + k, cy, 0.85) }
        }
      }
    }

    let lit: CGFloat
    switch state {
    case "listening": lit = 0.58 + 0.42 * speech
    case "acting": lit = 1.0
    case "thinking": lit = 0.72 + 0.14 * flicker
    default: lit = 0.52 + 0.10 * flicker
    }
    ctx.saveGState()
    ctx.addPath(CGPath(roundedRect: scr, cornerWidth: scrRad, cornerHeight: scrRad, transform: nil))
    ctx.clip()
    for (k, a0) in dots {
      let row = k / cols, col = k % cols
      let p = CGPoint(x: ox + (CGFloat(col) + 0.5) * pitch, y: oy + (CGFloat(row) + 0.5) * pitch)
      let a = max(0, min(1, a0 * lit * 1.12))
      fillCircle(
        ctx, c: p, r: pitch * (0.62 + 0.25 * glow),
        color: accent.withAlphaComponent(a * (0.20 + 0.22 * glow))
      )
      fillCircle(ctx, c: p, r: pitch * 0.30, color: accent.withAlphaComponent(min(1, a * 1.1)))
      if a > 0.55 {
        fillCircle(ctx, c: p, r: pitch * 0.13, color: ink.withAlphaComponent(min(1, (a - 0.35) * 0.9)))
      }
    }
    ctx.restoreGState()

    let stripX = body.minX + 0.91 * body.width
    if fine {
      let gy = body.maxY - 0.30 * body.height
      let holeR = max(0.5, r * 0.013)
      let spacing = max(1.3, r * 0.036)
      for i in -1...1 {
        for j in -1...1 {
          let off: CGFloat = (j % 2 == 0) ? 0 : 0.5
          fillCircle(
            ctx, c: CGPoint(x: stripX + CGFloat(i) * spacing + off * spacing, y: gy + CGFloat(j) * spacing * 0.9),
            r: holeR, color: screw.withAlphaComponent(0.85)
          )
        }
      }
      let slit = CGRect(x: stripX - r * 0.050, y: body.midY - r * 0.008, width: r * 0.10, height: r * 0.018)
      ctx.addPath(CGPath(roundedRect: slit, cornerWidth: slit.height / 2, cornerHeight: slit.height / 2, transform: nil))
      ctx.setFillColor(screw.cgColor)
      ctx.fillPath()
    }
    let keyRect = CGRect(
      x: stripX - r * 0.062, y: body.minY + 0.16 * body.height, width: r * 0.124, height: r * 0.052
    )
    ctx.addPath(CGPath(roundedRect: keyRect, cornerWidth: r * 0.018, cornerHeight: r * 0.018, transform: nil))
    ctx.setFillColor(key.cgColor)
    ctx.fillPath()
  }
}
