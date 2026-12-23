import AppKit

enum WorkingChipText {
  static func label(_ feed: TimingsFeed?) -> String? {
    guard let items = feed?.working?.items else { return nil }
    for item in items {
      if let s = item.short?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty {
        return s
      }
      if let s = short(item.text) { return s }
    }
    return nil
  }

  private static let stop: Set<String> = [
    "a", "an", "the", "and", "or", "but", "so", "to", "of", "in", "on", "at", "for", "with", "from", "by",
    "as", "about", "is", "are", "was", "were", "be", "been", "being", "it", "its", "it's", "this", "that",
    "these", "those", "we", "you", "i", "he", "she", "they", "me", "my", "your", "our", "their", "us", "them",
    "can", "could", "will", "would", "should", "do", "does", "did", "have", "has", "had", "just", "like",
    "kind", "kinda", "ok", "okay", "now", "also", "what", "what's", "how", "how's", "where", "when", "why",
    "who", "which", "if", "then", "there", "here", "not", "no", "yes", "um", "uh", "eh", "gonna", "going",
    "want", "wants", "wanted", "need", "needs", "needed", "one", "some", "any", "more", "very", "really",
    "thing", "things", "stuff", "let", "lets", "maybe", "please", "thanks", "thank", "tell", "say", "said",
    "see", "look", "well", "right", "yeah", "yep", "nope", "off", "out", "up", "down", "over", "under",
    "again", "still", "even", "only", "too", "much", "many", "make", "makes", "made", "get", "gets", "got",
    "getting", "go", "goes", "went", "come", "came", "know", "knows", "think", "thinks", "thought", "feel",
    "feels", "shall", "may", "might", "must", "am",
    "exactly", "excellent", "great", "awesome", "perfect", "cool", "super", "good", "fine",
    "absolutely", "definitely", "indeed", "sure", "able",
    "skysuit", "thread", "threads", "burst", "queue", "task", "tasks", "ask", "asks",
    "code", "codes", "designation", "designations",
  ]

  private static func isDesignation(_ w: String) -> Bool {
    if w.range(of: "[0-9]", options: .regularExpression) != nil { return true }
    return w.range(of: "^[A-Z]{2,}$", options: .regularExpression) != nil
  }

  static func short(_ text: String?) -> String? {
    let raw = (text ?? "").replacingOccurrences(of: "dealing with a message —", with: "")
    let pieces = raw.components(separatedBy: CharacterSet.alphanumerics.inverted).filter { $0.count >= 2 }
    var kept: [String] = []
    for w in pieces where !stop.contains(w.lowercased()) && !isDesignation(w) {
      kept.append(w)
      if kept.count >= 3 { break }
    }
    return kept.isEmpty ? nil : kept.joined(separator: " ")
  }
}

enum WorkingChipLayout {
  static let gapBelowAvatar: CGFloat = 8
  static let fontSize: CGFloat = 11
  static let paddingX: CGFloat = 9
  static let paddingY: CGFloat = 4
  static let corner: CGFloat = 9
  static let maxWidth: CGFloat = 260

  static var reservedHeight: CGFloat = 0

  static func size(for text: String) -> NSSize {
    let font = SkysuitFont.monospaced(fontSize, weight: .semibold)
    let w = ceil((text as NSString).size(withAttributes: [.font: font]).width)
    let h = ceil(font.ascender - font.descender) + paddingY * 2
    return NSSize(width: min(maxWidth, w + paddingX * 2), height: h)
  }

  static func textRect(in bounds: NSRect) -> NSRect {
    NSRect(
      x: paddingX,
      y: paddingY,
      width: max(0, bounds.width - paddingX * 2),
      height: max(0, bounds.height - paddingY * 2)
    )
  }

  static func origin(text: String, lensFrame: NSRect) -> NSPoint {
    let s = size(for: text)
    return NSPoint(x: lensFrame.midX - s.width / 2, y: lensFrame.minY - gapBelowAvatar - s.height)
  }
}

final class WorkingChipView: NSView {
  var look = SkinLook(skin: nil)
  var text: String = ""

  override func draw(_ dirtyRect: NSRect) {
    guard let ctx = NSGraphicsContext.current?.cgContext else { return }
    let path = CGPath(roundedRect: bounds, cornerWidth: WorkingChipLayout.corner, cornerHeight: WorkingChipLayout.corner, transform: nil)
    ctx.setFillColor(look.surface.cgColor)
    ctx.addPath(path)
    ctx.fillPath()
    ctx.setStrokeColor(look.accentSoft.cgColor)
    ctx.setLineWidth(1)
    ctx.addPath(path)
    ctx.strokePath()

    let font = SkysuitFont.monospaced(WorkingChipLayout.fontSize, weight: .semibold)
    let para = NSMutableParagraphStyle()
    para.alignment = .center
    para.lineBreakMode = .byTruncatingTail
    let attrs: [NSAttributedString.Key: Any] = [
      .font: font,
      .foregroundColor: look.accent,
      .paragraphStyle: para,
    ]
    let rect = WorkingChipLayout.textRect(in: bounds)
    (text as NSString).draw(in: rect, withAttributes: attrs)
  }

  override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

final class WorkingChipPanel {
  private let panel: NSPanel
  private let view: WorkingChipView
  private(set) var label: String?

  init(lensFrame: NSRect) {
    let size = WorkingChipLayout.size(for: "…")
    let origin = WorkingChipLayout.origin(text: "…", lensFrame: lensFrame)
    let panel = NSPanel(
      contentRect: NSRect(origin: origin, size: size),
      styleMask: [.borderless, .nonactivatingPanel],
      backing: .buffered,
      defer: false
    )
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.hasShadow = false
    panel.level = .floating
    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
    panel.ignoresMouseEvents = true
    panel.isMovableByWindowBackground = false

    let view = WorkingChipView(frame: NSRect(origin: .zero, size: size))
    panel.contentView = view
    self.panel = panel
    self.view = view
  }

  var isVisible: Bool { panel.isVisible }
  var frame: NSRect { panel.frame }

  @discardableResult
  func render(label: String?, lensFrame: NSRect) -> Bool {
    let next = (label?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 }
    guard let next else {
      let changed = WorkingChipLayout.reservedHeight != 0
      WorkingChipLayout.reservedHeight = 0
      self.label = nil
      panel.orderOut(nil)
      return changed
    }
    let size = WorkingChipLayout.size(for: next)
    let reserved = size.height + WorkingChipLayout.gapBelowAvatar
    let changed = reserved != WorkingChipLayout.reservedHeight
    WorkingChipLayout.reservedHeight = reserved
    let x = lensFrame.midX - size.width / 2
    let y = lensFrame.minY - WorkingChipLayout.gapBelowAvatar - size.height
    panel.setFrame(NSRect(x: x, y: y, width: size.width, height: size.height), display: true)
    view.frame = NSRect(origin: .zero, size: size)
    view.text = next
    view.needsDisplay = true
    self.label = next
    panel.orderFrontRegardless()
    return changed
  }

  func hide() {
    WorkingChipLayout.reservedHeight = 0
    panel.orderOut(nil)
  }

  func apply(look: SkinLook) {
    view.look = look
    view.needsDisplay = true
  }
}
