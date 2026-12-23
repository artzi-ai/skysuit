import AppKit

/// THE WORKBOARD DETAIL FLOATY: hovering a row of the workboard
/// card opens a second floaty TO THE RIGHT OF THE CARD with that item's details —
/// the kind and ref, the whole title, the long `detail` text (the card's row only
/// has room for a truncated title) and where it comes from (area · since).
///
/// PINNED: clicking a row keeps that item ACTIVE — the floaty stays
/// open for it, becomes clickable, and gains TABS: DETAILS | CONVERSATION. The
/// conversation tab shows the thread with the agent for this item and a composer
/// that triggers a CALL to the agent (the item's key/ref/title/detail ride the ask).
///
/// Pure geometry first (`WorkboardDetailLayout`) so the size, the wrapped text
/// blocks and the placement are testable without a window; the view and the
/// panel below are only the drawing and the window.

/// The floaty's two tabs (only drawn when pinned — a hover floaty is click-through).
enum WorkboardDetailTab: String {
  case details
  case conversation

  static let all: [WorkboardDetailTab] = [.details, .conversation]

  var title: String { self == .details ? "Details" : "Conversation" }
}

enum WorkboardDetailLayout {
  static let width: CGFloat = 380
  static let padX: CGFloat = 14
  static let padTop: CGFloat = 11
  static let padBottom: CGFloat = 11
  static let corner: CGFloat = 12
  /// the gap between the workboard card and the detail floaty
  static let gap: CGFloat = 8
  /// the screen inset
  static let screenInset: CGFloat = 8
  static let kindHeight: CGFloat = 16
  static let blockGap: CGFloat = 6

  // the pinned floaty: tab bar + conversation body + composer
  static let tabsHeight: CGFloat = 22
  static let tabsGap: CGFloat = 4
  static let tabsPadX: CGFloat = 8
  static let conversationBodyMin: CGFloat = 60
  static let conversationBodyMax: CGFloat = 280
  static let conversationGap: CGFloat = 8
  static let composerHeight: CGFloat = 26
  static let composerGap: CGFloat = 8
  static let callButtonWidth: CGFloat = 52

  static let titleFont = NSFont.systemFont(ofSize: 13, weight: .semibold)
  static let detailFont = NSFont.systemFont(ofSize: 12, weight: .regular)
  static let runsFont = NSFont.monospacedSystemFont(ofSize: 10.5, weight: .regular)
  static let footerFont = NSFont.systemFont(ofSize: 10.5, weight: .regular)
  static let tabFont = NSFont.systemFont(ofSize: 11.5, weight: .semibold)

  enum Role { case kind, title, detail, runs, footer }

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

  /// The section label for a kind (the board's own words; anything unknown is
  /// uppercased as-is).
  static func label(for kind: String) -> String {
    if let known = WorkboardLayout.sections.first(where: { $0.kind == kind }) { return known.label }
    return kind.uppercased()
  }

  /// The footer line: `area · since <HH:mm>Z` — whichever parts the item has.
  static func footer(for row: WorkboardRow) -> String {
    var parts: [String] = []
    if let area = row.area, !area.trimmingCharacters(in: .whitespaces).isEmpty { parts.append(area) }
    if let since = row.since, let stamp = clock(since) { parts.append("since \(stamp)") }
    return parts.joined(separator: " · ")
  }

  /// `2026-12-26T17:01:40.991Z` → `17:01Z`; nil when the value is not a timestamp.
  static func clock(_ since: String) -> String? {
    guard since.count >= 16 else { return nil }
    let chars = Array(since)
    guard chars[10] == "T" else { return nil }
    let hh = String(chars[11..<13])
    let mm = String(chars[14..<16])
    guard Int(hh) != nil, Int(mm) != nil else { return nil }
    return "\(hh):\(mm)Z"
  }

  static func textHeight(_ text: String, font: NSFont, width: CGFloat) -> CGFloat {
    guard !text.isEmpty, width > 0 else { return 0 }
    let attrs: [NSAttributedString.Key: Any] = [.font: font]
    let r = (text as NSString).boundingRect(
      with: NSSize(width: width, height: .greatestFiniteMagnitude),
      options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: attrs)
    return ceil(r.height)
  }

  static func textWidth(_ text: String, font: NSFont) -> CGFloat {
    ceil((text as NSString).size(withAttributes: [.font: font]).width)
  }

  /// The RUNS block: every run that worked on this item — the
  /// previous ones and the current one. One wrapped paragraph under a count:
  ///   RUNS · 3
  ///   ● bm554pvct working · qjez9mhrd 17:02Z · gjycsqdct 17:04Z
  static func runsText(for row: WorkboardRow) -> String {
    guard !row.runs.isEmpty else { return "" }
    var parts: [String] = []
    for r in row.runs {
      if r.state == "running" {
        parts.append("● \(r.id) working")
        continue
      }
      var s = r.id
      if let at = r.at, let c = clock(at) { s += " \(c)" }
      if r.state == "failed" { s += " failed" }
      parts.append(s)
    }
    return "RUNS · \(row.runs.count)\n" + parts.joined(separator: " · ")
  }

  /// The floaty's content, top to bottom: kind line, title, detail, runs, footer.
  /// Empty pieces are dropped; a detail that repeats the title is not drawn twice.
  static func blocks(for row: WorkboardRow, width: CGFloat = width) -> [Block] {
    var out: [Block] = [Block(role: .kind, text: label(for: row.kind), height: kindHeight)]
    let inner = max(1, width - padX * 2)
    let title = row.title.trimmingCharacters(in: .whitespacesAndNewlines)
    if !title.isEmpty {
      out.append(
        Block(role: .title, text: title, height: textHeight(title, font: titleFont, width: inner)))
    }
    let detail = (row.detail ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    if !detail.isEmpty, detail != title {
      out.append(
        Block(
          role: .detail, text: detail, height: textHeight(detail, font: detailFont, width: inner)))
    }
    let runs = runsText(for: row)
    if !runs.isEmpty {
      out.append(
        Block(role: .runs, text: runs, height: textHeight(runs, font: runsFont, width: inner)))
    }
    let foot = footer(for: row)
    if !foot.isEmpty {
      out.append(
        Block(
          role: .footer, text: foot, height: textHeight(foot, font: footerFont, width: inner)))
    }
    return out
  }

  /// The floaty's size. A HOVER floaty is the details blocks alone;
  /// a PINNED floaty adds the tab bar and, on the conversation tab, the
  /// thread body + the composer.
  static func size(
    for row: WorkboardRow, width: CGFloat = width, pinned: Bool = false,
    tab: WorkboardDetailTab = .details, messages: [WorkboardMessage] = []
  ) -> NSSize {
    let blocks = blocks(for: row, width: width)
    var h = padTop + padBottom
    for (i, b) in blocks.enumerated() {
      h += b.height
      if i > 0 { h += blockGap }
    }
    if pinned {
      h += blockGap + tabsHeight
      if tab == .conversation {
        h += blockGap + conversationGap
          + WorkboardConversationLayout.bodyHeight(messages: messages, width: width)
          + composerGap + composerHeight
      }
    }
    return NSSize(width: width, height: ceil(h))
  }

  /// Lay the blocks out inside a floaty of `size` (view coordinates, origin bottom-left).
  static func place(_ blocks: [Block], in size: NSSize, topInset: CGFloat = 0) -> [Placed] {
    var out: [Placed] = []
    var y = size.height - padTop - topInset
    for (i, b) in blocks.enumerated() {
      if i > 0 { y -= blockGap }
      let rect = NSRect(x: padX, y: y - b.height, width: size.width - padX * 2, height: b.height)
      out.append(Placed(role: b.role, text: b.text, rect: rect))
      y -= b.height
    }
    return out
  }

  /// The pinned floaty's tab hit rects (view coordinates), starting at `top` (the
  /// y of the tab bar's top edge). The bar sits under the kind line.
  static func tabRects(width: CGFloat, top: CGFloat) -> [(tab: WorkboardDetailTab, rect: NSRect)] {
    var out: [(WorkboardDetailTab, NSRect)] = []
    var x = padX
    for t in WorkboardDetailTab.all {
      let w = textWidth(t.title, font: tabFont) + tabsPadX * 2
      out.append((t, NSRect(x: x, y: top - tabsHeight, width: w, height: tabsHeight)))
      x += w + tabsGap
    }
    return out
  }

  /// Where the detail floaty goes: TO THE RIGHT of the workboard card, its top
  /// aligned with the hovered row (so it reads as that row's own panel). When the
  /// right side has no room it flips to the card's left; always clamped inside the
  /// screen's visible frame.
  ///
  /// `cardFrame` and `rowScreen` are screen coordinates; `screen` the visible frame.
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

final class WorkboardDetailView: NSView {
  var row: WorkboardRow? {
    didSet {
      needsDisplay = true
      syncComposer()
    }
  }
  var pinned = false {
    didSet {
      needsDisplay = true
      syncComposer()
    }
  }
  var tab: WorkboardDetailTab = .details {
    didSet {
      needsDisplay = true
      syncComposer()
    }
  }
  var messages: [WorkboardMessage] = [] { didSet { needsDisplay = true } }
  var onTab: ((WorkboardDetailTab) -> Void)?
  var onCall: ((String) -> Void)?

  private let composer = NSTextField()
  private let callButton = NSButton(title: "Call", target: nil, action: nil)

  override var isOpaque: Bool { false }

  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    composer.placeholderString = "Ask the agent about this item…"
    composer.font = NSFont.systemFont(ofSize: 12)
    composer.isEditable = true
    composer.isBordered = true
    composer.bezelStyle = .roundedBezel
    composer.usesSingleLineMode = true
    composer.target = self
    composer.action = #selector(callTapped)
    callButton.target = self
    callButton.action = #selector(callTapped)
    callButton.bezelStyle = .rounded
    callButton.font = NSFont.systemFont(ofSize: 11.5)
    addSubview(composer)
    addSubview(callButton)
    syncComposer()
  }

  required init?(coder: NSCoder) { fatalError("WorkboardDetailView is code-only") }

  private var showsComposer: Bool { pinned && tab == .conversation }

  private func syncComposer() {
    composer.isHidden = !showsComposer
    callButton.isHidden = !showsComposer
    layoutComposer()
  }

  private func layoutComposer() {
    guard showsComposer else { return }
    let L = WorkboardDetailLayout.self
    let h = L.composerHeight
    let y = L.padBottom
    let btnW = L.callButtonWidth
    let fieldW = max(10, bounds.width - L.padX * 2 - btnW - 6)
    composer.frame = NSRect(x: L.padX, y: y, width: fieldW, height: h)
    callButton.frame = NSRect(x: L.padX + fieldW + 6, y: y, width: btnW, height: h)
  }

  override func layout() {
    super.layout()
    layoutComposer()
  }

  @objc private func callTapped() {
    let text = composer.stringValue
    guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
    onCall?(text)
    composer.stringValue = ""
  }

  var composerText: String {
    get { composer.stringValue }
    set { composer.stringValue = newValue }
  }

  override func mouseDown(with event: NSEvent) {
    let p = convert(event.locationInWindow, from: nil)
    if pinned, let row {
      let blocks = WorkboardDetailLayout.blocks(for: row, width: bounds.width)
      let kindH = blocks.first?.height ?? WorkboardDetailLayout.kindHeight
      let top = bounds.height - WorkboardDetailLayout.padTop - kindH - WorkboardDetailLayout.blockGap
      for hit in WorkboardDetailLayout.tabRects(width: bounds.width, top: top) {
        if hit.rect.contains(p) {
          onTab?(hit.tab)
          return
        }
      }
    }
    super.mouseDown(with: event)
  }

  private let kindAttrs: [NSAttributedString.Key: Any] = [
    .font: NSFont.systemFont(ofSize: 10, weight: .semibold),
    .foregroundColor: NSColor(white: 0.55, alpha: 1),
  ]
  private let refAttrs: [NSAttributedString.Key: Any] = [
    .font: NSFont.systemFont(ofSize: 11, weight: .regular),
    .foregroundColor: NSColor(white: 0.5, alpha: 1),
  ]
  private let titleAttrs: [NSAttributedString.Key: Any] = [
    .font: WorkboardDetailLayout.titleFont,
    .foregroundColor: NSColor(white: 0.95, alpha: 1),
  ]
  private let detailAttrs: [NSAttributedString.Key: Any] = [
    .font: WorkboardDetailLayout.detailFont,
    .foregroundColor: NSColor(white: 0.86, alpha: 1),
  ]
  private let runsAttrs: [NSAttributedString.Key: Any] = [
    .font: WorkboardDetailLayout.runsFont,
    .foregroundColor: NSColor(white: 0.72, alpha: 1),
  ]
  private let footerAttrs: [NSAttributedString.Key: Any] = [
    .font: WorkboardDetailLayout.footerFont,
    .foregroundColor: NSColor(white: 0.5, alpha: 1),
  ]
  private let tabActiveAttrs: [NSAttributedString.Key: Any] = [
    .font: WorkboardDetailLayout.tabFont,
    .foregroundColor: NSColor(white: 0.95, alpha: 1),
  ]
  private let tabIdleAttrs: [NSAttributedString.Key: Any] = [
    .font: WorkboardDetailLayout.tabFont,
    .foregroundColor: NSColor(white: 0.5, alpha: 1),
  ]
  private let msgHeaderAttrs: [NSAttributedString.Key: Any] = [
    .font: WorkboardConversationLayout.headerFont,
    .foregroundColor: NSColor(white: 0.62, alpha: 1),
  ]
  private let msgAgentAttrs: [NSAttributedString.Key: Any] = [
    .font: WorkboardConversationLayout.headerFont,
    .foregroundColor: NSColor(calibratedRed: 0.38, green: 0.68, blue: 1.0, alpha: 1),
  ]
  private let msgReplyAttrs: [NSAttributedString.Key: Any] = [
    .font: WorkboardConversationLayout.replyFont,
    .foregroundColor: NSColor(white: 0.5, alpha: 1),
  ]
  private let msgBodyAttrs: [NSAttributedString.Key: Any] = [
    .font: WorkboardConversationLayout.messageFont,
    .foregroundColor: NSColor(white: 0.9, alpha: 1),
  ]
  private let hintAttrs: [NSAttributedString.Key: Any] = [
    .font: WorkboardConversationLayout.messageFont,
    .foregroundColor: NSColor(white: 0.5, alpha: 1),
  ]

  override func draw(_ dirtyRect: NSRect) {
    guard let row else { return }
    // the card — the workboard card's own look, so the two read as one object
    let bg = NSColor(calibratedWhite: 0.09, alpha: 0.94)
    let card = NSBezierPath(
      roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: WorkboardDetailLayout.corner,
      yRadius: WorkboardDetailLayout.corner)
    bg.setFill()
    card.fill()
    NSColor(white: 1, alpha: 0.14).setStroke()
    card.lineWidth = 1
    card.stroke()

    let blocks = WorkboardDetailLayout.blocks(for: row, width: bounds.width)
    let placed = WorkboardDetailLayout.place(blocks, in: bounds.size)
    // the kind line is always drawn (both tabs, hover and pinned)
    guard let first = placed.first else { return }
    drawBlock(first, row: row)
    let kindBottom = first.rect.minY

    if !pinned || tab == .details {
      for p in placed.dropFirst() { drawBlock(p, row: row) }
      return
    }

    // PINNED: the tab bar sits under the kind line, the tab's
    // content below it.
    let L = WorkboardDetailLayout.self
    let tabTop = kindBottom - L.blockGap
    for hit in L.tabRects(width: bounds.width, top: tabTop) {
      let active = hit.tab == tab
      (hit.tab.title as NSString).draw(
        at: NSPoint(x: hit.rect.minX + L.tabsPadX, y: hit.rect.minY + 4),
        withAttributes: active ? tabActiveAttrs : tabIdleAttrs)
      if active {
        NSColor(calibratedRed: 0.38, green: 0.68, blue: 1.0, alpha: 1).setFill()
        NSRect(x: hit.rect.minX + L.tabsPadX, y: hit.rect.minY - 1, width: hit.rect.width - L.tabsPadX * 2, height: 1.5)
          .fill()
      }
    }
    NSColor(white: 1, alpha: 0.08).setFill()
    NSRect(x: L.padX, y: tabTop - L.tabsHeight - 2, width: bounds.width - L.padX * 2, height: 1).fill()

    let contentTop = tabTop - L.tabsHeight - L.blockGap - L.conversationGap
    switch tab {
    case .details:
      var y = contentTop + L.conversationGap
      for b in blocks.dropFirst() {
        let rect = NSRect(x: L.padX, y: y - b.height, width: bounds.width - L.padX * 2, height: b.height)
        drawBlock(WorkboardDetailLayout.Placed(role: b.role, text: b.text, rect: rect), row: row)
        y -= b.height + L.blockGap
      }
    case .conversation:
      let inner = bounds.width - L.padX * 2
      let lines = WorkboardConversationLayout.lines(messages: messages, width: bounds.width)
      if lines.isEmpty {
        ("No messages yet — write below to call the agent about this item." as NSString).draw(
          with: NSRect(x: L.padX, y: contentTop - L.conversationBodyMin, width: inner, height: L.conversationBodyMin),
          options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: hintAttrs)
      } else {
        let visible = WorkboardConversationLayout.visibleLines(lines, available: contentTop - L.padBottom - L.composerHeight - L.composerGap)
        var y = contentTop
        for line in visible {
          let header = line.header as NSString
          header.draw(
            at: NSPoint(x: L.padX, y: y - WorkboardConversationLayout.headerHeight + 2),
            withAttributes: line.isAgent ? msgAgentAttrs : msgHeaderAttrs)
          y -= WorkboardConversationLayout.headerHeight
          if let note = line.replyNote {
            (note as NSString).draw(
              at: NSPoint(x: L.padX, y: y - WorkboardConversationLayout.replyLineHeight + 2),
              withAttributes: msgReplyAttrs)
            y -= WorkboardConversationLayout.replyLineHeight
          }
          let bodyH = line.height - WorkboardConversationLayout.headerHeight
            - (line.replyNote != nil ? WorkboardConversationLayout.replyLineHeight : 0)
          (line.body as NSString).draw(
            with: NSRect(x: L.padX, y: y - bodyH, width: inner, height: bodyH),
            options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: msgBodyAttrs)
          y -= bodyH + WorkboardConversationLayout.messageGap
        }
      }
    }
  }

  private func drawBlock(_ p: WorkboardDetailLayout.Placed, row: WorkboardRow) {
    switch p.role {
    case .kind:
      let dot = NSBezierPath(
        ovalIn: NSRect(
          x: p.rect.minX, y: p.rect.midY - 3.5, width: 7, height: 7))
      WorkboardLayout.color(for: row.kind).setFill()
      dot.fill()
      (p.text as NSString).draw(
        at: NSPoint(x: p.rect.minX + 12, y: p.rect.midY - p.rect.height / 2),
        withAttributes: kindAttrs)
      if !row.ref.isEmpty {
        let refText = row.ref as NSString
        let rs = refText.size(withAttributes: refAttrs)
        refText.draw(
          at: NSPoint(x: bounds.width - WorkboardDetailLayout.padX - rs.width, y: p.rect.midY - rs.height / 2),
          withAttributes: refAttrs)
      }
    case .title:
      (p.text as NSString).draw(
        with: p.rect, options: [.usesLineFragmentOrigin, .usesFontLeading],
        attributes: titleAttrs)
    case .detail:
      (p.text as NSString).draw(
        with: p.rect, options: [.usesLineFragmentOrigin, .usesFontLeading],
        attributes: detailAttrs)
    case .runs:
      (p.text as NSString).draw(
        with: p.rect, options: [.usesLineFragmentOrigin, .usesFontLeading],
        attributes: runsAttrs)
    case .footer:
      (p.text as NSString).draw(
        with: p.rect, options: [.usesLineFragmentOrigin, .usesFontLeading],
        attributes: footerAttrs)
    }
  }
}

/// A borderless panel that CAN become key (so the composer's text field takes
/// typing) without activating the app — the workboard floaty.
final class WorkboardDetailPanelWindow: NSPanel {
  override var canBecomeKey: Bool { true }
  override var canBecomeMain: Bool { false }
}

/// The detail floaty's window: borderless, floating. In HOVER mode it is
/// click-through (the mouse stays on the workboard card); when PINNED it
/// takes clicks (tabs, composer) and can become key for typing.
final class WorkboardDetailPanel {
  private let panel: WorkboardDetailPanelWindow
  private let view: WorkboardDetailView

  init() {
    let size = NSSize(width: WorkboardDetailLayout.width, height: 80)
    let panel = WorkboardDetailPanelWindow(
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
    panel.hidesOnDeactivate = false

    let view = WorkboardDetailView(frame: NSRect(origin: .zero, size: size))
    view.autoresizingMask = [.width, .height]
    panel.contentView = view
    self.panel = panel
    self.view = view
  }

  var isVisible: Bool { panel.isVisible }
  var frame: NSRect { panel.frame }
  var onTab: ((WorkboardDetailTab) -> Void)? {
    get { view.onTab }
    set { view.onTab = newValue }
  }
  var onCall: ((String) -> Void)? {
    get { view.onCall }
    set { view.onCall = newValue }
  }
  var tab: WorkboardDetailTab { view.tab }

  /// Show `row`'s details beside the workboard card (`cardFrame`, screen coords),
  /// its top aligned to the hovered row (`rowScreen`) — the HOVER floaty:
  /// tabs never drawn, click-through.
  func show(row: WorkboardRow, rowScreen: NSRect, cardFrame: NSRect, screen: NSRect) {
    view.pinned = false
    view.tab = .details
    view.messages = []
    view.row = row
    applyFrame(row: row, rowScreen: rowScreen, cardFrame: cardFrame, screen: screen)
    panel.ignoresMouseEvents = true
  }

  /// Show the ACTIVE item's PINNED floaty: interactive, with the
  /// Details | Conversation tabs and the conversation thread.
  func showPinned(
    row: WorkboardRow, rowScreen: NSRect, cardFrame: NSRect, screen: NSRect,
    tab: WorkboardDetailTab, messages: [WorkboardMessage]
  ) {
    view.pinned = true
    view.tab = tab
    view.messages = messages
    view.row = row
    applyFrame(row: row, rowScreen: rowScreen, cardFrame: cardFrame, screen: screen, pinned: true, tab: tab, messages: messages)
    panel.ignoresMouseEvents = false
    panel.orderFrontRegardless()
  }

  private func applyFrame(
    row: WorkboardRow, rowScreen: NSRect, cardFrame: NSRect, screen: NSRect,
    pinned: Bool = false, tab: WorkboardDetailTab = .details, messages: [WorkboardMessage] = []
  ) {
    let size = WorkboardDetailLayout.size(
      for: row, pinned: pinned, tab: tab, messages: messages)
    let frame = WorkboardDetailLayout.placement(
      cardFrame: cardFrame, rowScreen: rowScreen, size: size, screen: screen)
    panel.setFrame(frame, display: true)
    view.frame = NSRect(origin: .zero, size: frame.size)
    view.needsDisplay = true
    panel.orderFrontRegardless()
  }

  func hide() {
    if panel.isVisible { panel.orderOut(nil) }
  }
}
