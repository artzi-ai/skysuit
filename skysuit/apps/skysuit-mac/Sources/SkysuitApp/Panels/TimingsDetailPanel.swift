import AppKit
import Foundation

/// THE TIMINGS DETAIL FLOATY: hovering a WORKING or QUEUE item
/// row of the timings window opens a second floaty TO THE RIGHT OF THE PANEL
/// with that item's details — the kind, 4-char code and priority, the whole
/// text (the row wraps it to 32 chars a line), the run's live step detail
/// (WORKING only), and where it stands (since when, its age, and for a
/// collapsed QUEUE group how many utterances it stands for).
///
/// Pure geometry first (`TimingsDetailLayout`) so the size, the wrapped text
/// blocks and the placement are testable without a window; the view and the
/// panel below are only the drawing and the window.

/// The details of ONE hoverable timings item row — carried on `TimingsRow.item`
/// so the view can resolve a hovered row back to the item it stands for.
struct TimingsItemDetail: Equatable {
  let kind: String  // "QUEUE" · "WORKING"
  let code: String?
  let priority: String?
  let text: String
  let detail: String?
  let at: String?
  let count: Int?
  let id: String?
}

enum TimingsDetailLayout {
  static let width: CGFloat = 360
  static let padX: CGFloat = 14
  static let padTop: CGFloat = 11
  static let padBottom: CGFloat = 11
  static let corner: CGFloat = 12
  /// the gap between the timings window and the detail floaty
  static let gap: CGFloat = 8
  /// the smallest distance kept from the screen's visible edge
  static let screenInset: CGFloat = 8
  static let headHeight: CGFloat = 16
  static let blockGap: CGFloat = 6

  static let headFont = NSFont.monospacedSystemFont(ofSize: 10, weight: .semibold)
  static let titleFont = NSFont.monospacedSystemFont(ofSize: 12, weight: .semibold)
  static let detailFont = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
  static let footerFont = NSFont.monospacedSystemFont(ofSize: 10, weight: .regular)

  enum Role { case head, title, detail, footer }

  struct Block: Equatable {
    let role: Role
    let text: String
    let height: CGFloat
  }

  /// One drawn block with its rect in the floaty's own (bottom-left) coordinates.
  struct Placed {
    let role: Role
    let text: String
    let rect: NSRect
  }

  /// `WORKING · SABC · P2` — the kind, the code and the priority, whichever parts exist.
  static func head(for item: TimingsItemDetail) -> String {
    var parts: [String] = [item.kind]
    if let code = item.code, !code.isEmpty { parts.append(code) }
    if let p = item.priority, !p.isEmpty { parts.append(p) }
    return parts.joined(separator: " · ")
  }

  /// `2026-12-26T17:01:40.991Z` → `17:01Z`; nil when the value is not a timestamp.
  static func clock(_ iso: String?) -> String? {
    guard let iso, iso.count >= 16 else { return nil }
    let chars = Array(iso)
    guard chars[10] == "T" else { return nil }
    let hh = String(chars[11..<13])
    let mm = String(chars[14..<16])
    guard Int(hh) != nil, Int(mm) != nil else { return nil }
    return "\(hh):\(mm)Z"
  }

  /// `since 17:01Z · 4 m 12 s · ×3 said` — whichever parts the item has.
  static func footer(for item: TimingsItemDetail, now: Date) -> String {
    var parts: [String] = []
    if let start = clock(item.at) { parts.append("since \(start)") }
    if let at = item.at, let t = TranscriptFeed.instant(at) {
      let age = max(0, now.timeIntervalSince(t) * 1000)
      parts.append(TimingsText.duration(age))
    }
    if let count = item.count, count > 1 { parts.append("×\(count) said") }
    return parts.joined(separator: " · ")
  }

  static func textHeight(_ text: String, font: NSFont, width: CGFloat) -> CGFloat {
    guard !text.isEmpty, width > 0 else { return 0 }
    let attrs: [NSAttributedString.Key: Any] = [.font: font]
    let r = (text as NSString).boundingRect(
      with: NSSize(width: width, height: .greatestFiniteMagnitude),
      options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: attrs)
    return ceil(r.height)
  }

  /// The floaty's content, top to bottom: head line, full title, the working
  /// run's step detail, footer. Empty pieces are dropped; a detail that repeats
  /// the title is not drawn twice.
  static func blocks(for item: TimingsItemDetail, now: Date, width: CGFloat = width) -> [Block] {
    var out: [Block] = [
      Block(role: .head, text: head(for: item), height: headHeight)
    ]
    let inner = max(1, width - padX * 2)
    let title = item.text.trimmingCharacters(in: .whitespacesAndNewlines)
    if !title.isEmpty {
      out.append(
        Block(role: .title, text: title, height: textHeight(title, font: titleFont, width: inner)))
    }
    let detail = (item.detail ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    if !detail.isEmpty, detail != title {
      out.append(
        Block(
          role: .detail, text: detail, height: textHeight(detail, font: detailFont, width: inner)))
    }
    let foot = footer(for: item, now: now)
    if !foot.isEmpty {
      out.append(
        Block(role: .footer, text: foot, height: textHeight(foot, font: footerFont, width: inner)))
    }
    return out
  }

  static func size(for item: TimingsItemDetail, now: Date, width: CGFloat = width) -> NSSize {
    let blocks = blocks(for: item, now: now, width: width)
    var h = padTop + padBottom
    for (i, b) in blocks.enumerated() {
      h += b.height
      if i > 0 { h += blockGap }
    }
    return NSSize(width: width, height: ceil(h))
  }

  /// Lay the blocks out inside a floaty of `size` (view coordinates, origin bottom-left).
  static func place(_ blocks: [Block], in size: NSSize) -> [Placed] {
    var out: [Placed] = []
    var y = size.height - padTop
    for (i, b) in blocks.enumerated() {
      if i > 0 { y -= blockGap }
      let rect = NSRect(x: padX, y: y - b.height, width: size.width - padX * 2, height: b.height)
      out.append(Placed(role: b.role, text: b.text, rect: rect))
      y -= b.height
    }
    return out
  }

  /// Where the detail floaty goes: TO THE RIGHT of the timings window, its top
  /// aligned with the hovered row (so it reads as that row's own panel). When
  /// the right side has no room it flips to the window's left; always clamped
  /// inside the screen's visible frame.
  ///
  /// `cardFrame` (the timings window) and `rowScreen` are screen coordinates;
  /// `screen` the visible frame.
  static func placement(cardFrame: NSRect, rowScreen: NSRect, size: NSSize, screen: NSRect)
    -> NSRect
  {
    let right = cardFrame.maxX + gap
    var x = right
    if right + size.width > screen.maxX - screenInset {
      x = cardFrame.minX - size.width - gap
    }
    let minX = screen.minX + screenInset
    let maxX = max(minX, screen.maxX - size.width - screenInset)
    x = min(max(x, minX), maxX)

    // top aligned with the hovered row, then kept inside the screen
    var y = rowScreen.maxY - size.height
    let minY = screen.minY + screenInset
    let maxY = max(minY, screen.maxY - size.height - screenInset)
    y = min(max(y, minY), maxY)
    return NSRect(x: x.rounded(), y: y.rounded(), width: size.width, height: size.height)
  }
}

final class TimingsDetailView: NSView {
  var item: TimingsItemDetail? { didSet { needsDisplay = true } }
  var now: Date = Date()
  var look = SkinLook(skin: nil)

  override var isOpaque: Bool { false }

  private var headAttrs: [NSAttributedString.Key: Any] {
    [.font: TimingsDetailLayout.headFont, .foregroundColor: look.accent]
  }
  private var idAttrs: [NSAttributedString.Key: Any] {
    [.font: TimingsDetailLayout.footerFont, .foregroundColor: look.inkDim]
  }
  private var titleAttrs: [NSAttributedString.Key: Any] {
    [.font: TimingsDetailLayout.titleFont, .foregroundColor: look.ink]
  }
  private var detailAttrs: [NSAttributedString.Key: Any] {
    [.font: TimingsDetailLayout.detailFont, .foregroundColor: look.ink.withAlphaComponent(0.88)]
  }
  private var footerAttrs: [NSAttributedString.Key: Any] {
    [.font: TimingsDetailLayout.footerFont, .foregroundColor: look.inkDim]
  }

  override func draw(_ dirtyRect: NSRect) {
    guard let item else { return }
    // the timings window's own look (skin surface + accent stroke) so the two
    // read as one object
    let card = NSBezierPath(
      roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: TimingsDetailLayout.corner,
      yRadius: TimingsDetailLayout.corner)
    look.surface.setFill()
    card.fill()
    look.accentSoft.setStroke()
    card.lineWidth = 1
    card.stroke()

    let blocks = TimingsDetailLayout.blocks(for: item, now: now, width: bounds.width)
    for p in TimingsDetailLayout.place(blocks, in: bounds.size) {
      switch p.role {
      case .head:
        (p.text as NSString).draw(
          at: NSPoint(x: p.rect.minX, y: p.rect.midY - p.rect.height / 2), withAttributes: headAttrs)
        if let id = item.id, !id.isEmpty {
          let idText = id as NSString
          let s = idText.size(withAttributes: idAttrs)
          idText.draw(
            at: NSPoint(
              x: bounds.width - TimingsDetailLayout.padX - s.width,
              y: p.rect.midY - s.height / 2), withAttributes: idAttrs)
        }
      case .title:
        (p.text as NSString).draw(
          with: p.rect, options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: titleAttrs)
      case .detail:
        (p.text as NSString).draw(
          with: p.rect, options: [.usesLineFragmentOrigin, .usesFontLeading],
          attributes: detailAttrs)
      case .footer:
        (p.text as NSString).draw(
          with: p.rect, options: [.usesLineFragmentOrigin, .usesFontLeading],
          attributes: footerAttrs)
      }
    }
  }
}

/// The detail floaty's window: borderless, never key, click-through (the mouse
/// stays on the timings window — the floaty only tells), hung just right of the
/// timings window.
final class TimingsDetailPanel {
  private let panel: NSPanel
  private let view: TimingsDetailView

  init() {
    let size = NSSize(width: TimingsDetailLayout.width, height: 80)
    let panel = NSPanel(
      contentRect: NSRect(origin: .zero, size: size),
      styleMask: [.borderless, .nonactivatingPanel],
      backing: .buffered,
      defer: false
    )
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.hasShadow = true
    panel.level = .floating
    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
    panel.ignoresMouseEvents = true
    panel.isMovableByWindowBackground = false
    panel.becomesKeyOnlyIfNeeded = true
    panel.isReleasedWhenClosed = false

    let view = TimingsDetailView(frame: NSRect(origin: .zero, size: size))
    view.autoresizingMask = [.width, .height]
    panel.contentView = view
    self.panel = panel
    self.view = view
  }

  var isVisible: Bool { panel.isVisible }
  var frame: NSRect { panel.frame }

  /// Show `item`'s details beside the timings window (`cardFrame`, screen coords),
  /// its top aligned to the hovered row (`rowScreen`).
  func show(
    item: TimingsItemDetail, now: Date, rowScreen: NSRect, cardFrame: NSRect, screen: NSRect,
    look: SkinLook? = nil
  ) {
    if let look { view.look = look }
    let size = TimingsDetailLayout.size(for: item, now: now)
    let frame = TimingsDetailLayout.placement(
      cardFrame: cardFrame, rowScreen: rowScreen, size: size, screen: screen)
    view.item = item
    view.now = now
    panel.setFrame(frame, display: true)
    view.frame = NSRect(origin: .zero, size: frame.size)
    view.needsDisplay = true
    panel.orderFrontRegardless()
  }

  func setLook(_ look: SkinLook) {
    view.look = look
    view.needsDisplay = true
  }

  func hide() {
    if panel.isVisible { panel.orderOut(nil) }
  }
}
