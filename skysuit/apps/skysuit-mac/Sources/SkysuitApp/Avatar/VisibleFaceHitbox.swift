import AppKit
import ImageIO

enum VisibleFaceHitbox {
  static let maskColumns = 128
  static let alphaThreshold: UInt8 = 32

  static func faceRect(in slot: CGRect, look: SkinLook, state: String, morph: Double? = nil) -> CGRect? {
    guard let g = geometry(slot: slot, look: look) else { return nil }
    let m = morphValue(morph, state: state, expands: look.faceExpands)
    if m <= 0.004 { return g.restingRect(in: slot) }
    if m >= 0.996 { return g.awakeRect(in: slot) }
    let front = max(1, m * g.awakeHeight)
    let restingDrawn = m < 0.20
    let depth = max(front, restingDrawn ? g.restingHeight : 0)
    let width = max(slot.width, restingDrawn ? g.restingWidth : 0)
    return CGRect(x: slot.midX - width / 2, y: slot.maxY - depth, width: width, height: depth)
  }

  static func contains(_ point: CGPoint, in slot: CGRect, look: SkinLook, state: String, morph: Double? = nil) -> Bool? {
    guard let g = geometry(slot: slot, look: look) else { return nil }
    let m = morphValue(morph, state: state, expands: look.faceExpands)
    if m <= 0.004 { return g.resting.covers(point, in: g.restingRect(in: slot)) }
    if m >= 0.996 { return g.awake.covers(point, in: g.awakeRect(in: slot)) }
    let front = max(1, m * g.awakeHeight)
    if point.y >= slot.maxY - front, g.awake.covers(point, in: g.awakeRect(in: slot)) { return true }
    if m < 0.20, g.resting.covers(point, in: g.restingRect(in: slot)) { return true }
    return false
  }

  private struct FaceGeometry {
    let awake: Artwork
    let resting: Artwork
    let awakeHeight: CGFloat
    let restingWidth: CGFloat
    let restingHeight: CGFloat

    func awakeRect(in slot: CGRect) -> CGRect {
      CGRect(x: slot.minX, y: slot.maxY - awakeHeight, width: slot.width, height: awakeHeight)
    }

    func restingRect(in slot: CGRect) -> CGRect {
      CGRect(
        x: slot.midX - restingWidth / 2, y: slot.maxY - restingHeight,
        width: restingWidth, height: restingHeight)
    }
  }

  private static func morphValue(_ morph: Double?, state: String, expands: Bool = true) -> CGFloat {
    if !expands { return 0 }
    if let morph, morph.isFinite, morph >= 0 { return CGFloat(max(0, min(1, morph))) }
    return BubblePresentation.isAwake(state) ? 1 : 0
  }

  private static func geometry(slot: CGRect, look: SkinLook) -> FaceGeometry? {
    guard let face = look.face, let idlePath = face.idle,
      let awake = artwork(face.image), let resting = artwork(idlePath)
    else { return nil }
    let w = slot.width
    let hA = w * CGFloat(awake.height) / CGFloat(awake.width)
    let slotSpan = CGFloat(look.slot?.span ?? 1)
    let notchW = w / (slotSpan > 0 ? slotSpan : 1)
    let wR =
      face.idleSpan.map { notchW * CGFloat($0) }
      ?? (w * CGFloat(resting.width) / CGFloat(awake.width))
    let hR = wR * CGFloat(resting.height) / CGFloat(resting.width)
    return FaceGeometry(awake: awake, resting: resting, awakeHeight: hA, restingWidth: wR, restingHeight: hR)
  }

  private struct Artwork {
    let width: Int
    let height: Int
    let cols: Int
    let rows: Int
    let alpha: [UInt8]

    func covers(_ point: CGPoint, in rect: CGRect) -> Bool {
      guard rect.width > 0, rect.height > 0, rect.contains(point) else { return false }
      let u = (point.x - rect.minX) / rect.width
      let v = (rect.maxY - point.y) / rect.height
      let col = max(0, min(cols - 1, Int(u * CGFloat(cols))))
      let row = max(0, min(rows - 1, Int(v * CGFloat(rows))))
      return alpha[row * cols + col] >= VisibleFaceHitbox.alphaThreshold
    }
  }

  private static var artworkCache: [String: Artwork] = [:]

  private static func artwork(_ path: String) -> Artwork? {
    let mtime =
      (try? FileManager.default.attributesOfItem(atPath: path)[.modificationDate] as? Date)?
      .timeIntervalSince1970 ?? 0
    let key = "\(path)|\(mtime)"
    if let hit = artworkCache[key] { return hit }
    guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
      let img = CGImageSourceCreateImageAtIndex(src, 0, nil),
      img.width > 0, img.height > 0
    else { return nil }
    let cols = maskColumns
    let rows = max(8, Int((CGFloat(cols) * CGFloat(img.height) / CGFloat(img.width)).rounded()))
    var buf = [UInt8](repeating: 0, count: cols * rows * 4)
    buf.withUnsafeMutableBytes { raw in
      guard let base = raw.bindMemory(to: UInt8.self).baseAddress,
        let c = CGContext(
          data: base, width: cols, height: rows, bitsPerComponent: 8, bytesPerRow: cols * 4,
          space: CGColorSpaceCreateDeviceRGB(),
          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
      else { return }
      c.interpolationQuality = .low
      c.clear(CGRect(x: 0, y: 0, width: cols, height: rows))
      c.draw(img, in: CGRect(x: 0, y: 0, width: cols, height: rows))
    }
    var alpha = [UInt8](repeating: 0, count: cols * rows)
    for i in 0..<(cols * rows) { alpha[i] = buf[i * 4 + 3] }
    let art = Artwork(width: img.width, height: img.height, cols: cols, rows: rows, alpha: alpha)
    if artworkCache.count > 8 { artworkCache = [:] }
    artworkCache[key] = art
    return art
  }
}
