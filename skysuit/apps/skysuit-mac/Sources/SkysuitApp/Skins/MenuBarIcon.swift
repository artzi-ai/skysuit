import AppKit

enum MenuBarIcon {
  static func image() -> NSImage {
    let size = NSSize(width: 18, height: 18)
    let image = NSImage(size: size)
    image.lockFocus()
    NSColor.black.setStroke()
    let ring = NSBezierPath(ovalIn: NSRect(x: 2.5, y: 2.5, width: 13, height: 13))
    ring.lineWidth = 1.5
    ring.stroke()
    NSColor.black.setFill()
    NSBezierPath(ovalIn: NSRect(x: 7, y: 7, width: 4, height: 4)).fill()
    image.unlockFocus()
    image.isTemplate = true
    return image
  }

  static func wingsImage(root: URL) -> NSImage {
    var candidates: [URL] = [root.appendingPathComponent("assets/brand/menubar-wings.png")]
    if let res = Bundle.main.resourceURL {
      candidates.append(res.appendingPathComponent("assets/brand/menubar-wings.png"))
    }
    for file in candidates {
      guard let img = NSImage(contentsOf: file), img.isValid else { continue }
      img.size = NSSize(width: 18, height: 18)
      img.isTemplate = true
      return img
    }
    return image()
  }

  static func image(look: SkinLook, state: String = "idle", level: Double = 0, muted: Bool = false) -> NSImage {
    let size = NSSize(width: 18, height: 18)
    let image = NSImage(size: size)
    image.lockFocus()
    if let ctx = NSGraphicsContext.current?.cgContext {
      SkinGlyph.draw(
        in: ctx,
        rect: CGRect(x: 0, y: 0, width: size.width, height: size.height),
        look: look,
        state: state,
        level: level,
        phase: 0,
        muted: muted
      )
    }
    image.unlockFocus()
    image.isTemplate = false
    return image
  }
}
