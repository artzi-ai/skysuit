import AppKit

enum SkysuitFont {
  private static let lock = NSLock()
  private static var cache: [String: NSFont] = [:]

  static func monospaced(_ size: CGFloat, weight: NSFont.Weight = .regular) -> NSFont {
    let bold = weight.rawValue >= NSFont.Weight.semibold.rawValue
    let key = "\(size)-\(bold ? "bold" : "regular")"
    lock.lock()
    defer { lock.unlock() }
    if let cached = cache[key] { return cached }
    var font = NSFont(name: bold ? "Menlo-Bold" : "Menlo-Regular", size: size)
    if font == nil { font = NSFont.userFixedPitchFont(ofSize: size) }
    let resolved = font ?? NSFont.monospacedSystemFont(ofSize: size, weight: weight)
    cache[key] = resolved
    return resolved
  }
}
