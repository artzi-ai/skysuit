import AppKit
import Foundation

extension SkinGlyph {
  /// Wheatley — the floating sphere: a white shell with one bright blue eye
  /// and a chrome bail. It spins about its vertical axis and bobs up and down as it floats;
  /// the eye rides the front longitude, so it turns away behind the shell for half the turn.
  static func drawWheatley(
    _ ctx: CGContext, c: CGPoint, r: CGFloat, look: SkinLook, state: String, level lvl: CGFloat, phase ph: CGFloat
  ) {
    let shell = paletteColor(look, "shell", NSColor(srgbRed: 0.92, green: 0.94, blue: 0.96, alpha: 1))
    let shellShade = paletteColor(look, "shell-shade", NSColor(srgbRed: 0.50, green: 0.55, blue: 0.60, alpha: 1))
    let metal = paletteColor(look, "metal", NSColor(srgbRed: 0.62, green: 0.67, blue: 0.72, alpha: 1))
    let bezel = paletteColor(look, "bezel", NSColor(srgbRed: 0.10, green: 0.13, blue: 0.17, alpha: 1))
    let pupil = paletteColor(look, "pupil", NSColor(calibratedWhite: 0.03, alpha: 1))
    let iris = look.accent
    let glow = CGFloat(look.behaviourParam("wheatley-orb", "glow") ?? 0.6)
    let bobAmp = CGFloat(look.behaviourParam("wheatley-orb", "bob") ?? 0.07)
    let spinTurns = CGFloat(look.behaviourParam("wheatley-orb", "spin") ?? 1)

    let speech: CGFloat = state == "listening" ? SkinGlyph.speechEnvelope(lvl) : 0
    let flicker = 0.5 + 0.5 * sin(ph * 2 * .pi)

    // Float: bob up and down (the whole body stays inside the slot square).
    let bob = sin(ph * 2 * .pi) * r * bobAmp
    let cc = CGPoint(x: c.x, y: c.y + bob)
    let bodyR = r * 0.72

    // Spin: the shell turns about its vertical axis, one full turn per phase loop.
    let spin = ph * 2 * .pi * spinTurns
    let front = cos(spin)   // the eye side facing the viewer: +1 square on, 0 edge-on, -1 behind

    let lit: CGFloat
    switch state {
    case "listening": lit = 0.62 + 0.38 * speech
    case "acting": lit = 1.0
    case "thinking": lit = 0.56 + 0.12 * flicker
    default: lit = 0.44 + 0.08 * flicker
    }

    // The chrome bail on top of the shell turns with the body: an arch seen from the side,
    // narrowed as it swings round to the front/back.
    drawWheatleyBail(ctx, c: cc, R: bodyR, widthFactor: 0.40 + 0.36 * abs(sin(spin)), metal: metal, bezel: bezel)

    // The shell: a soft sphere, light from the upper left, shade round the lower right.
    let bodyRect = CGRect(x: cc.x - bodyR, y: cc.y - bodyR, width: bodyR * 2, height: bodyR * 2)
    ctx.saveGState()
    ctx.addEllipse(in: bodyRect)
    ctx.clip()
    let midShade = shell.blended(withFraction: 0.34, of: shellShade) ?? shellShade
    let darkShade = shellShade.blended(withFraction: 0.30, of: .black) ?? shellShade
    if let grad = CGGradient(
      colorsSpace: CGColorSpaceCreateDeviceRGB(),
      colors: [shell.cgColor, midShade.cgColor, darkShade.cgColor] as CFArray,
      locations: [0.0, 0.62, 1.0]
    ) {
      ctx.drawRadialGradient(
        grad,
        startCenter: CGPoint(x: cc.x - bodyR * 0.34, y: cc.y + bodyR * 0.40),
        startRadius: 0,
        endCenter: CGPoint(x: cc.x, y: cc.y),
        endRadius: bodyR * 1.10,
        options: [.drawsAfterEndLocation]
      )
    }

    // Shell panel seams — the visible half of a meridian: it travels from the left limb to the
    // centre line to the right limb as the shell spins (one arc, bulging toward the side it is on).
    for (offset, strength) in [(CGFloat(0.35), CGFloat(0.46)), (CGFloat(1.30), CGFloat(0.40)), (CGFloat(2.90), CGFloat(0.46)), (CGFloat(4.05), CGFloat(0.38)), (CGFloat(5.10), CGFloat(0.42))] {
      let lon = spin + offset
      let depth = cos(lon)
      guard depth > 0.04 else { continue }
      let bulge = sin(lon) * bodyR * 0.985
      ctx.saveGState()
      ctx.setStrokeColor(bezel.withAlphaComponent(strength * min(1, depth + 0.25)).cgColor)
      ctx.setLineWidth(max(1, bodyR * 0.032))
      ctx.setLineJoin(.round)
      let pts = 28
      ctx.move(to: CGPoint(x: cc.x, y: cc.y - bodyR * 0.985))
      for i in 1...pts {
        let lat = -CGFloat.pi / 2 + CGFloat(i) / CGFloat(pts) * .pi
        ctx.addLine(to: CGPoint(x: cc.x + bulge * cos(lat), y: cc.y + sin(lat) * bodyR * 0.985))
      }
      ctx.strokePath()
      ctx.restoreGState()
    }

    // A rotating panel hatch on the shell above the eye line.
    let markLon = spin + 1.7
    if cos(markLon) > 0.05 {
      let lat: CGFloat = 0.48
      let mx = cc.x + sin(markLon) * cos(lat) * bodyR * 0.94
      let my = cc.y + sin(lat) * bodyR * 0.94
      let mw = max(1.5, bodyR * 0.16 * cos(markLon))
      let mh = bodyR * 0.09
      let rect = CGRect(x: mx - mw / 2, y: my - mh / 2, width: mw, height: mh)
      ctx.saveGState()
      ctx.addPath(CGPath(roundedRect: rect, cornerWidth: mh * 0.4, cornerHeight: mh * 0.4, transform: nil))
      ctx.setFillColor(bezel.withAlphaComponent(0.30 + 0.25 * cos(markLon)).cgColor)
      ctx.fillPath()
      ctx.restoreGState()
    }

    // The eye rides the front longitude: when the shell turns past the limb the eye turns away
    // and the back of the sphere (plain shell + the bail) faces the viewer.
    if front > 0.005 {
      let eyeR = bodyR * 0.47
      let ex = cc.x + sin(spin) * bodyR * 0.80
      let ey = cc.y + bodyR * 0.02
      let squash = max(0.04, pow(front, 1.5))
      ctx.saveGState()
      ctx.translateBy(x: ex, y: ey)
      ctx.scaleBy(x: squash, y: 1)
      drawWheatleyEye(
        ctx, r: eyeR, state: state, lit: lit, speech: speech, flicker: flicker, phase: ph,
        iris: iris, pupil: pupil, bezel: bezel, shell: shell, glow: glow
      )
      ctx.restoreGState()
    }
    ctx.restoreGState()

    // Rim: a thin dark edge and a soft light rim on the upper left.
    strokeCircle(ctx, c: cc, r: bodyR, width: max(1, bodyR * 0.035), color: bezel.withAlphaComponent(0.65))
    ctx.saveGState()
    ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.40).cgColor)
    ctx.setLineWidth(max(1, bodyR * 0.024))
    ctx.addArc(center: cc, radius: bodyR * 0.965, startAngle: .pi * 0.42, endAngle: .pi * 0.82, clockwise: false)
    ctx.strokePath()
    ctx.restoreGState()
  }

  static func drawWheatleyBail(
    _ ctx: CGContext, c: CGPoint, R: CGFloat, widthFactor: CGFloat, metal: NSColor, bezel: NSColor
  ) {
    let w = R * max(0.16, min(0.74, widthFactor))
    // The bail's two ends sit ON the shell silhouette (never floating); its crown stays at a
    // constant height above the ball so the arch reads at every spin angle.
    let shoulder = c.y + sqrt(max(0, R * R - w * w)) - R * 0.04
    let crown = c.y + R * 1.20
    let ctrlY = (crown - 0.25 * shoulder) / 0.75
    let path = CGMutablePath()
    path.move(to: CGPoint(x: c.x - w, y: shoulder))
    path.addCurve(
      to: CGPoint(x: c.x + w, y: shoulder),
      control1: CGPoint(x: c.x - w * 0.70, y: ctrlY),
      control2: CGPoint(x: c.x + w * 0.70, y: ctrlY)
    )
    ctx.saveGState()
    ctx.addPath(path)
    ctx.setStrokeColor(bezel.withAlphaComponent(0.85).cgColor)
    ctx.setLineWidth(max(1.5, R * 0.115))
    ctx.setLineCap(.round)
    ctx.strokePath()
    ctx.addPath(path)
    ctx.setStrokeColor(metal.cgColor)
    ctx.setLineWidth(max(1, R * 0.075))
    ctx.strokePath()
    ctx.restoreGState()
  }

  /// The eye (local coords: centre at the origin, radius `eyeR`). Drawn inside the body clip and
  /// the horizontal squashing transform the spin applies.
  static func drawWheatleyEye(
    _ ctx: CGContext, r eyeR: CGFloat, state: String, lit: CGFloat, speech: CGFloat, flicker: CGFloat,
    phase ph: CGFloat, iris: NSColor, pupil: NSColor, bezel: NSColor, shell: NSColor, glow: CGFloat
  ) {
    // socket ring: a dark recess with an inner shadow and a thin rim light
    fillCircle(ctx, c: .zero, r: eyeR * 1.08, color: bezel)
    strokeCircle(ctx, c: .zero, r: eyeR * 1.08, width: max(1, eyeR * 0.07), color: NSColor.black.withAlphaComponent(0.55))
    strokeCircle(ctx, c: .zero, r: eyeR * 1.00, width: max(1, eyeR * 0.06), color: NSColor.black.withAlphaComponent(0.50))
    ctx.saveGState()
    ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.22).cgColor)
    ctx.setLineWidth(max(1, eyeR * 0.045))
    ctx.addArc(center: .zero, radius: eyeR * 1.04, startAngle: .pi * 0.45, endAngle: .pi * 0.85, clockwise: false)
    ctx.strokePath()
    ctx.restoreGState()

    let glowAmt: CGFloat
    switch state {
    case "listening": glowAmt = 0.30 + 0.45 * speech
    case "acting": glowAmt = 0.50
    case "thinking": glowAmt = 0.22
    default: glowAmt = 0.10
    }
    radialGlow(ctx, c: .zero, r: eyeR * 1.30, color: iris, alpha: min(1, glowAmt * glow * 1.6))

    // aperture
    let irisR = eyeR * 0.84
    ctx.saveGState()
    ctx.addEllipse(in: CGRect(x: -irisR, y: -irisR, width: irisR * 2, height: irisR * 2))
    ctx.clip()
    let irisCore = iris.blended(withFraction: 0.55, of: .white) ?? iris
    let irisDeep = iris.blended(withFraction: 0.55, of: .black) ?? iris
    if let grad = CGGradient(
      colorsSpace: CGColorSpaceCreateDeviceRGB(),
      colors: [
        irisCore.withAlphaComponent(0.50 + 0.50 * lit).cgColor,
        iris.withAlphaComponent(0.50 + 0.50 * lit).cgColor,
        irisDeep.cgColor,
      ] as CFArray,
      locations: [0.0, 0.55, 1.0]
    ) {
      ctx.drawRadialGradient(
        grad,
        startCenter: CGPoint(x: -irisR * 0.12, y: irisR * 0.14), startRadius: 0,
        endCenter: .zero, endRadius: irisR, options: [.drawsAfterEndLocation]
      )
    }
    // aperture blade segments
    ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.10 + 0.14 * lit).cgColor)
    ctx.setLineWidth(max(1, eyeR * 0.035))
    for i in 0..<8 {
      let a = CGFloat(i) * .pi / 4 + 0.2
      ctx.move(to: CGPoint(x: cos(a) * irisR * 0.42, y: sin(a) * irisR * 0.42))
      ctx.addLine(to: CGPoint(x: cos(a) * irisR * 0.96, y: sin(a) * irisR * 0.96))
    }
    ctx.strokePath()

    // iris bright ring
    let ringAlpha: CGFloat = state == "acting" ? 0.85 : 0.25 + 0.45 * lit
    strokeCircle(ctx, c: .zero, r: irisR * 0.80, width: max(1, eyeR * 0.05), color: irisCore.withAlphaComponent(ringAlpha))

    // pupil: dilates with speech; glances while thinking
    var px: CGFloat = 0
    var py: CGFloat = 0
    if state == "thinking" {
      let a = ph * 2 * .pi
      px = cos(a) * irisR * 0.30
      py = sin(a * 2) * irisR * 0.20
    }
    let dilate: CGFloat
    switch state {
    case "listening": dilate = 0.26 + 0.14 * speech
    case "acting": dilate = 0.34
    case "thinking": dilate = 0.20
    default: dilate = 0.30
    }
    fillCircle(ctx, c: CGPoint(x: px, y: py), r: irisR * dilate, color: pupil)
    if state == "thinking" {
      spinArc(ctx, c: CGPoint(x: px, y: py), r: irisR * 0.60, width: max(1.2, eyeR * 0.085), color: irisCore, phase: ph)
    }

    // specular highlights
    fillCircle(ctx, c: CGPoint(x: -irisR * 0.36, y: irisR * 0.40), r: irisR * 0.16, color: NSColor.white.withAlphaComponent(0.85))
    fillCircle(ctx, c: CGPoint(x: irisR * 0.30, y: -irisR * 0.30), r: irisR * 0.08, color: NSColor.white.withAlphaComponent(0.55))

    // eyelid: a shell-coloured shutter cap (idle = half-lidded, listening = wide open)
    let lid: CGFloat
    switch state {
    case "listening": lid = 0.0
    case "acting": lid = 0.20
    case "thinking": lid = 0.04
    default: lid = 0.32
    }
    if lid > 0.01 {
      let lidY = irisR - 2 * irisR * lid
      let halfChord = sqrt(max(0, irisR * irisR - lidY * lidY))
      let bulge = halfChord * 0.34
      let lidColor = shell.blended(withFraction: 0.22, of: .black) ?? shell
      let lidPath = CGMutablePath()
      lidPath.move(to: CGPoint(x: -halfChord, y: lidY))
      lidPath.addQuadCurve(to: CGPoint(x: halfChord, y: lidY), control: CGPoint(x: 0, y: lidY - bulge))
      lidPath.addLine(to: CGPoint(x: irisR * 1.2, y: irisR * 1.2))
      lidPath.addLine(to: CGPoint(x: -irisR * 1.2, y: irisR * 1.2))
      lidPath.closeSubpath()
      ctx.addPath(lidPath)
      ctx.setFillColor(lidColor.cgColor)
      ctx.fillPath()
      ctx.setStrokeColor(bezel.withAlphaComponent(0.85).cgColor)
      ctx.setLineWidth(max(1, eyeR * 0.05))
      ctx.move(to: CGPoint(x: -halfChord, y: lidY))
      ctx.addQuadCurve(to: CGPoint(x: halfChord, y: lidY), control: CGPoint(x: 0, y: lidY - bulge))
      ctx.strokePath()
    }
    ctx.restoreGState()

    // acting: a four-tick focus reticle outside the socket (its own state signature)
    if state == "acting" {
      reticleTicks(ctx, c: .zero, ringR: eyeR * 1.30, width: max(1.2, eyeR * 0.07), color: irisCore)
    }
  }
}
