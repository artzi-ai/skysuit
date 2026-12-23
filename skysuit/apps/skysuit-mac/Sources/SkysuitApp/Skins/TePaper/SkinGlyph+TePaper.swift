import AppKit
import Foundation

extension SkinGlyph {
  static func drawTePaper(
    _ ctx: CGContext, c: CGPoint, r: CGFloat, look: SkinLook, state: String,
    level lvl: CGFloat, phase ph: CGFloat
  ) {
    let body = teBody(c, r)
    let shell = paletteColor(look, "shell", NSColor(srgbRed: 0.882, green: 0.878, blue: 0.855, alpha: 1))
    let shellHi = paletteColor(look, "shell-hi", NSColor(srgbRed: 0.95, green: 0.945, blue: 0.925, alpha: 1))
    let shellDark = paletteColor(look, "shell-dark", NSColor(srgbRed: 0.73, green: 0.72, blue: 0.68, alpha: 1))
    let bezel = paletteColor(look, "bezel", NSColor(srgbRed: 0.808, green: 0.804, blue: 0.78, alpha: 1))
    let paper = paletteColor(look, "screen", NSColor(srgbRed: 0.847, green: 0.859, blue: 0.835, alpha: 1))
    let ink = paletteColor(look, "ink", NSColor(srgbRed: 0.141, green: 0.149, blue: 0.157, alpha: 1))
    let key = paletteColor(look, "key", NSColor(srgbRed: 0.941, green: 0.345, blue: 0.141, alpha: 1))
    let metal = paletteColor(look, "metal", NSColor(srgbRed: 0.69, green: 0.698, blue: 0.686, alpha: 1))
    let fine = r >= 30
    let speech: CGFloat = state == "listening" ? SkinGlyph.speechEnvelope(lvl) : 0

    let rad = body.height * 0.075
    let bodyPath = CGPath(roundedRect: body, cornerWidth: rad, cornerHeight: rad, transform: nil)
    ctx.addPath(bodyPath)
    ctx.setFillColor(shell.cgColor)
    ctx.fillPath()

    let roller = CGRect(
      x: body.minX + 0.08 * body.width, y: body.maxY - 0.055 * body.height,
      width: 0.07 * body.width, height: 0.075 * body.height
    )
    ctx.addPath(CGPath(roundedRect: roller, cornerWidth: roller.height / 2, cornerHeight: roller.height / 2, transform: nil))
    ctx.setFillColor(metal.cgColor)
    ctx.fillPath()
    if fine {
      ctx.setStrokeColor(shellDark.cgColor)
      ctx.setLineWidth(max(1, r * 0.006))
      for i in 1...4 {
        let x = roller.minX + roller.width * CGFloat(i) / 5
        ctx.move(to: CGPoint(x: x, y: roller.minY + roller.height * 0.20))
        ctx.addLine(to: CGPoint(x: x, y: roller.maxY - roller.height * 0.20))
      }
      ctx.strokePath()
    }
    let keyRect = CGRect(
      x: body.minX + 0.58 * body.width, y: body.maxY - 0.030 * body.height,
      width: 0.07 * body.width, height: 0.038 * body.height
    )
    ctx.addPath(CGPath(roundedRect: keyRect, cornerWidth: keyRect.height / 2, cornerHeight: keyRect.height / 2, transform: nil))
    ctx.setFillColor(key.cgColor)
    ctx.fillPath()
    if fine {
      let roundKey = CGPoint(x: body.minX + 0.775 * body.width, y: body.maxY - 0.004 * body.height)
      fillCircle(ctx, c: roundKey, r: 0.019 * body.width, color: shellHi)
      strokeCircle(ctx, c: roundKey, r: 0.019 * body.width, width: max(1, r * 0.010), color: shellDark)
      let dial = CGRect(
        x: body.minX - 0.018 * body.width, y: body.midY - 0.060 * body.height,
        width: 0.036 * body.width, height: 0.12 * body.height
      )
      ctx.addPath(CGPath(roundedRect: dial, cornerWidth: dial.height * 0.2, cornerHeight: dial.height * 0.2, transform: nil))
      ctx.setFillColor(shellHi.cgColor)
      ctx.fillPath()
      ctx.addPath(CGPath(roundedRect: dial, cornerWidth: dial.height * 0.2, cornerHeight: dial.height * 0.2, transform: nil))
      ctx.setStrokeColor(shellDark.cgColor)
      ctx.setLineWidth(max(1, r * 0.008))
      ctx.strokePath()
      ctx.addPath(bodyPath)
      ctx.setStrokeColor(shellDark.withAlphaComponent(0.9).cgColor)
      ctx.setLineWidth(max(1, r * 0.012))
      ctx.strokePath()
    }

    if fine { teScrews(ctx, body: body, r: r, head: ink.withAlphaComponent(0.85), pin: shell) }

    if fine {
      let gx = body.minX + 0.18 * body.width
      let gy = body.maxY - 0.075 * body.height
      let holeR = max(0.5, r * 0.010)
      let step = 0.015 * body.width
      for row in 0..<2 {
        for i in 0..<9 {
          fillCircle(
            ctx, c: CGPoint(x: gx + CGFloat(i) * step, y: gy - CGFloat(row) * step * 0.9),
            r: holeR, color: ink.withAlphaComponent(0.8)
          )
        }
      }
      ctx.move(to: CGPoint(x: body.minX + 0.04 * body.width, y: body.maxY - 0.195 * body.height))
      ctx.addLine(to: CGPoint(x: body.maxX - 0.04 * body.width, y: body.maxY - 0.195 * body.height))
      ctx.setStrokeColor(shellDark.withAlphaComponent(0.55).cgColor)
      ctx.setLineWidth(max(1, r * 0.008))
      ctx.strokePath()
    }

    let scr = CGRect(
      x: body.minX + 0.10 * body.width, y: body.minY + 0.14 * body.height,
      width: 0.80 * body.width, height: 0.58 * body.height
    )
    ctx.addPath(CGPath(
      roundedRect: scr.insetBy(dx: -r * 0.024, dy: -r * 0.024),
      cornerWidth: rad * 0.9, cornerHeight: rad * 0.9, transform: nil
    ))
    ctx.setFillColor(bezel.cgColor)
    ctx.fillPath()
    let scrPath = CGPath(roundedRect: scr, cornerWidth: rad * 0.35, cornerHeight: rad * 0.35, transform: nil)
    ctx.addPath(scrPath)
    ctx.setFillColor(paper.cgColor)
    ctx.fillPath()
    ctx.addPath(scrPath)
    ctx.setStrokeColor(ink.withAlphaComponent(0.55).cgColor)
    ctx.setLineWidth(max(1, r * 0.010))
    ctx.strokePath()

    let cols = max(12, Int(look.behaviourParam("te-paper", "cols") ?? 72))
    let rows = max(6, Int(look.behaviourParam("te-paper", "rows") ?? 20))
    let pitch = min(scr.width / CGFloat(cols), scr.height / CGFloat(rows))
    let ox = scr.midX - pitch * CGFloat(cols) / 2
    let oy = scr.midY - pitch * CGFloat(rows) / 2
    var pix = Set<Int>()
    func put(_ col: Int, _ row: Int) {
      guard col >= 0, col < cols, row >= 0, row < rows else { return }
      pix.insert(row * cols + col)
    }
    let cx = CGFloat(cols - 1) / 2
    let midY = CGFloat(rows - 1) / 2
    let cy = rows / 2
    switch state {
    case "listening":
      let bars = 21
      for i in 0..<bars {
        let col = 6 + i * 3
        let d = CGFloat(i - (bars - 1) / 2) / CGFloat((bars - 1) / 2)
        let bell = 0.35 + 0.65 * abs(cos(d * 2.1))
        let wob = 0.62 + 0.38 * cos(ph * 2 * .pi + CGFloat(i) * 0.8)
        let amp = (0.30 + 0.85 * speech) * bell * wob
        let h = min(8, max(1, Int((amp * 7.4).rounded())))
        for k in 0..<h { put(col, cy + k); put(col, cy - 1 - k) }
      }
    case "thinking":
      let ringR: CGFloat = 6.6
      let head = ph * 2 * .pi
      for k in 0..<12 {
        let ang = 2 * .pi * CGFloat(k) / 12
        let px = Int((cx + ringR * cos(ang)).rounded())
        let py = Int((midY + ringR * sin(ang)).rounded())
        let rel = cos(ang - head)
        let size = rel > 0.80 ? 3 : (rel > 0.05 ? 2 : 1)
        let o = size / 2
        for a in 0..<size {
          for b in 0..<size { put(px - o + a, py - o + b) }
        }
      }
    case "acting":
      let x0 = 10, x1 = cols - 11, y0 = 1, y1 = rows - 2
      for k in 0..<9 {
        put(x0 + k, y1); put(x1 - k, y1); put(x0 + k, y0); put(x1 - k, y0)
        if k < 6 { put(x0, y1 - k); put(x1, y1 - k); put(x0, y0 + k); put(x1, y0 + k) }
      }
      for col in 0..<x0 { put(col, cy) }
      for col in (x1 + 1)..<cols { put(col, cy) }
      for dx in -8...8 {
        for dy in -8...8 {
          let d = (CGFloat(dx * dx + dy * dy)).squareRoot()
          if d > 4.0 && d < 5.6 { put(Int(cx) + dx, cy + dy) }
        }
      }
      for d in -1...1 {
        for e in -1...1 { put(Int(cx) + d, cy + e) }
      }
      for k in [7, -7] { put(Int(cx), cy + k); put(Int(cx) + 1, cy + k) }
      for k in [-11, 11] { put(Int(cx) + k, cy); put(Int(cx) + k, cy + 1) }
    default:
      let eyes = [Int((cx - 12.5).rounded()), Int((cx + 12.5).rounded())]
      for ec in eyes {
        for dx in -8...8 {
          for dy in -5...5 {
            let nx = CGFloat(dx) / 7.4
            let ny = CGFloat(dy) / 4.2
            let d = nx * nx + ny * ny
            if d > 0.62 && d < 1.25 { put(ec + dx, cy + dy) }
          }
        }
        put(ec - 1, cy); put(ec, cy); put(ec + 1, cy)
        put(ec - 1, cy + 1); put(ec, cy + 1); put(ec + 1, cy + 1)
        for k in -6...6 { put(ec + k, cy + 6) }
      }
    }
    ctx.saveGState()
    ctx.setShouldAntialias(false)
    ctx.setFillColor(ink.cgColor)
    for k in pix {
      let row = k / cols, col = k % cols
      ctx.fill(CGRect(
        x: ox + CGFloat(col) * pitch, y: oy + CGFloat(row) * pitch,
        width: pitch * 0.94, height: pitch * 0.94
      ))
    }
    ctx.restoreGState()
  }
}
