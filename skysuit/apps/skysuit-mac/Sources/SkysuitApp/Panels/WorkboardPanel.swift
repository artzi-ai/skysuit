import AppKit

/// THE WORKBOARD: the agent's own board — what it has open, what
/// questions wait on the wearer, and what it is working on right now. The data is
/// `<data>/workboard.json` (written by the agent's own sync, mirrored from a
/// Notion "Workboard items" database). The skysuit side is only the window: the
/// workbar's `workboard` button toggles it — the logic stays with the board.

/// One run that worked on an item: its id, when it started and
/// its state (the journal's `running` | `completed` | `failed`, nil when rolled).
struct WorkboardRun: Codable, Equatable {
  let id: String
  let at: String?
  let state: String?
}

struct WorkboardItem: Codable, Equatable {
  let key: String?
  let kind: String
  let area: String?
  let ref: String?
  let title: String
  let detail: String?
  let since: String?
  /// all the runs that worked on this item — previous and current 
  let runs: [WorkboardRun]?

  init(
    key: String?, kind: String, area: String?, ref: String?, title: String, detail: String?,
    since: String?, runs: [WorkboardRun]? = nil
  ) {
    self.key = key
    self.kind = kind
    self.area = area
    self.ref = ref
    self.title = title
    self.detail = detail
    self.since = since
    self.runs = runs
  }
}

struct WorkboardFeed: Codable, Equatable {
  let at: String?
  let items: [WorkboardItem]

  static let empty = WorkboardFeed(at: nil, items: [])
}

enum WorkboardFeedFile {
  static let fileName = "workboard.json"

  static func path(in dir: URL) -> URL { dir.appendingPathComponent(fileName) }

  static func read(dir: URL) -> WorkboardFeed {
    guard let data = try? Data(contentsOf: path(in: dir)),
      let feed = try? JSONDecoder().decode(WorkboardFeed.self, from: data)
    else { return .empty }
    return feed
  }
}

/// One drawn row of the board (a title + its ref), grouped under a kind. The
/// item's longer `detail`, `area` and `since` ride along for the hover floaty
/// — the row itself only draws the title and the ref.
struct WorkboardRow: Equatable {
  /// The item's own key from the feed (`next:4`, `run:abc123`, `book:day:R001`) — the
  /// join to the conversation thread. `""` when the feed gave none.
  let key: String
  let kind: String
  let title: String
  let ref: String
  let detail: String?
  let area: String?
  let since: String?
  /// every run that worked on this item — previous and current 
  let runs: [WorkboardRun]

  init(
    key: String = "", kind: String, title: String, ref: String, detail: String?,
    area: String?, since: String?, runs: [WorkboardRun] = []
  ) {
    self.key = key
    self.kind = kind
    self.title = title
    self.ref = ref
    self.detail = detail
    self.area = area
    self.since = since
    self.runs = runs
  }

  /// The key the conversation thread is stored under; falls back to kind|ref|title
  /// when the feed item carried no key.
  var rowKey: String { key.isEmpty ? "\(kind)|\(ref)|\(title)" : key }
}

struct WorkboardSection: Equatable {
  let kind: String
  let label: String
  /// every row of this kind — the view draws the first `maxRows` in a fixed-height
  /// viewport and scrolls the rest in place 
  let rows: [WorkboardRow]
  /// every row of this kind in the feed — the total the section title carries
  /// 
  let total: Int
  /// rows of this section that sit below the `maxRows` viewport (scrolled to)
  let more: Int
  /// true when the list is folded to its title line — its rows are neither drawn nor hit-tested
  let collapsed: Bool
}

enum WorkboardLayout {
  static let width: CGFloat = 560
  static let padX: CGFloat = 14
  static let padTop: CGFloat = 12
  static let padBottom: CGFloat = 10
  static let headerHeight: CGFloat = 30
  static let sectionHeight: CGFloat = 22
  static let rowHeight: CGFloat = 21
  static let sectionGap: CGFloat = 6
  static let footerHeight: CGFloat = 18
  /// every list on the card is a viewport this many rows tall; the rows past it
  /// scroll through the viewport in place 
  static let maxRows = 12
  static let corner: CGFloat = 12

  static let sections: [(kind: String, label: String)] = [
    ("question", "NEEDS YOUR WORD"),
    ("working", "WORKING ON"),
    ("open", "OPEN"),
  ]

  /// Build the card's sections. Every row of a kind rides in `rows`; the view
  /// draws the first `maxRows` of them in a fixed-height viewport and scrolls the
  /// rest in place — there is no "…and N more · click to show" step.
  /// `collapsed` holds the kinds folded to their title line: the
  /// section then shows only its heading (title + count) and no rows.
  static func build(_ feed: WorkboardFeed, collapsed: Set<String> = []) -> [WorkboardSection] {
    sections.compactMap { spec in
      let all = feed.items.filter { $0.kind == spec.kind }
      guard !all.isEmpty else { return nil }
      let rows = all.map {
        WorkboardRow(
          key: $0.key ?? "", kind: spec.kind, title: $0.title, ref: $0.ref ?? "",
          detail: $0.detail, area: $0.area, since: $0.since, runs: $0.runs ?? [])
      }
      return WorkboardSection(
        kind: spec.kind, label: spec.label, rows: rows, total: all.count,
        more: max(0, all.count - maxRows), collapsed: collapsed.contains(spec.kind))
    }
  }

  /// The section's title line: its label plus the TOTAL number of rows in the
  /// list ("NEEDS YOUR WORD · 34") — the count shows for every
  /// list.
  static func heading(_ section: WorkboardSection) -> String {
    "\(section.label) · \(section.total)"
  }

  /// The height of a section's row area: the `maxRows` viewport (or fewer rows
  /// when the list is shorter), and ZERO when the section is collapsed to its
  /// title. Rows past the viewport scroll through this
  /// fixed-height area.
  static func rowsHeight(_ section: WorkboardSection) -> CGFloat {
    guard !section.collapsed else { return 0 }
    return CGFloat(min(section.rows.count, maxRows)) * rowHeight
  }

  /// True when a section has rows below its `maxRows` viewport — it scrolls in
  /// place, with no click needed. A collapsed section shows no
  /// rows at all, so there is nothing to scroll.
  static func isScrollable(_ section: WorkboardSection) -> Bool {
    !section.collapsed && section.rows.count > maxRows
  }

  /// How far a section can scroll: the rows below the `maxRows` viewport.
  static func maxScroll(_ section: WorkboardSection) -> CGFloat {
    guard !section.collapsed else { return 0 }
    return max(0, CGFloat(section.rows.count - maxRows)) * rowHeight
  }

  static func clampScroll(_ offset: CGFloat, in section: WorkboardSection) -> CGFloat {
    min(max(0, offset), maxScroll(section))
  }

  /// The quiet caption on a scrollable section's heading line:
  /// how many rows sit above and below the `maxRows` viewport at `offset` —
  /// "15 before · 6 ahead" mid-list, "22 ahead" at the top, "22 before" at the
  /// end; "" when the whole list fits. A hint, never a control.
  static func scrollHint(_ section: WorkboardSection, offset: CGFloat) -> String {
    let visible = min(section.rows.count, maxRows)
    let clamped = clampScroll(offset, in: section)
    let first = min(
      max(0, Int((clamped / rowHeight).rounded())), max(0, section.rows.count - visible))
    let before = first
    let ahead = max(0, section.rows.count - first - visible)
    switch (before, ahead) {
    case (0, 0): return ""
    case (0, _): return "\(ahead) ahead"
    case (_, 0): return "\(before) before"
    default: return "\(before) before · \(ahead) ahead"
    }
  }

  static func size(sections: [WorkboardSection]) -> NSSize {
    var h = padTop + headerHeight + padBottom + footerHeight
    for s in sections {
      h += sectionHeight + rowsHeight(s) + sectionGap
    }
    if sections.isEmpty { h += 24 }
    return NSSize(width: width, height: ceil(h))
  }

  static func color(for kind: String) -> NSColor {
    switch kind {
    case "question": return NSColor(calibratedRed: 1.0, green: 0.78, blue: 0.28, alpha: 1)
    case "working": return NSColor(calibratedRed: 0.38, green: 0.68, blue: 1.0, alpha: 1)
    case "open": return NSColor(calibratedRed: 0.42, green: 0.82, blue: 0.52, alpha: 1)
    default: return NSColor(white: 0.7, alpha: 1)
    }
  }
}

final class WorkboardView: NSView {
  var sections: [WorkboardSection] = []
  var updatedAt: String?
  var total = 0
  var onClose: (() -> Void)?
  /// A row is hovered (`nil` = the pointer left the rows): the panel shows the
  /// detail floaty beside the card. The rect is the row's rect in
  /// this view's coordinates.
  var onHover: ((WorkboardRow?, NSRect) -> Void)?
  /// The ACTIVE (clicked, kept open) row's key; nil = hover mode.
  var activeKey: String? { didSet { needsDisplay = true } }
  /// The timings row the pointer is on: every workboard row it
  /// belongs to draws the accent band (the timings → workboard reverse).
  var timingsHighlight: TimingsHighlight? {
    didSet { if timingsHighlight != oldValue { needsDisplay = true } }
  }
  /// A row was clicked: the panel toggles it active (or releases it).
  var onActivate: ((WorkboardRow) -> Void)?
  /// A section's viewport scrolled to `offset`.
  var onScroll: ((String, CGFloat) -> Void)?
  /// A section's title line was clicked: the panel folds the
  /// list to its title + count, or unfolds it again.
  var onToggleCollapse: ((String) -> Void)?
  private var rowHits: [(rect: NSRect, row: WorkboardRow)] = []
  /// the clickable title lines of the sections (kind + its rect, view coords)
  private var titleHits: [(rect: NSRect, kind: String)] = []
  /// how far each section's viewport is scrolled down 
  private var scrollOffsets: [String: CGFloat] = [:]
  /// the scrollable viewports of the last draw (view coords) — a section with
  /// rows past `maxRows` 
  private var scrollAreas: [(rect: NSRect, kind: String)] = []
  /// The rect (view coords) of the row with `key`, from the last draw.
  func rowRect(key: String) -> NSRect? {
    rowHits.first { $0.row.rowKey == key }?.rect
  }
  /// The rect (view coords) of a section's clickable title line, from the last draw.
  func titleRect(kind: String) -> NSRect? {
    titleHits.first { $0.kind == kind }?.rect
  }
  /// The section whose title line covers `point` (nil = not a title), from the
  /// last draw.
  func titleKind(at point: NSPoint) -> String? {
    titleHits.first { $0.rect.contains(point) }?.kind
  }
  /// A click at `point`: when it lands on a section's title line the section is
  /// collapsed or expanded. Returns true when it was a title.
  @discardableResult
  func clickTitle(at point: NSPoint) -> Bool {
    guard let kind = titleKind(at: point) else { return false }
    onToggleCollapse?(kind)
    return true
  }
  private var hoverKey: String?
  private var hoverArea: NSTrackingArea?

  override var isOpaque: Bool { false }

  private let titleAttrs: [NSAttributedString.Key: Any] = [
    .font: NSFont.systemFont(ofSize: 13, weight: .semibold),
    .foregroundColor: NSColor(white: 0.95, alpha: 1),
  ]
  private let labelAttrs: [NSAttributedString.Key: Any] = [
    .font: NSFont.systemFont(ofSize: 10, weight: .semibold),
    .foregroundColor: NSColor(white: 0.55, alpha: 1),
  ]
  private let rowAttrs: [NSAttributedString.Key: Any] = [
    .font: NSFont.systemFont(ofSize: 12.5, weight: .regular),
    .foregroundColor: NSColor(white: 0.92, alpha: 1),
  ]
  private let refAttrs: [NSAttributedString.Key: Any] = [
    .font: NSFont.systemFont(ofSize: 11, weight: .regular),
    .foregroundColor: NSColor(white: 0.5, alpha: 1),
  ]
  private let moreAttrs: [NSAttributedString.Key: Any] = [
    .font: NSFont.systemFont(ofSize: 11, weight: .regular),
    .foregroundColor: NSColor(white: 0.5, alpha: 1),
  ]
  /// the quiet "scroll for N more" caption on a scrollable section's heading line
  /// — a hint, never a control: scrolling needs no click
  private let scrollHintAttrs: [NSAttributedString.Key: Any] = [
    .font: NSFont.systemFont(ofSize: 10, weight: .medium),
    .foregroundColor: NSColor(white: 0.65, alpha: 1),
  ]

  /// Scroll a section's viewport by `dy` points (positive = further down); returns
  /// the offset it settled at, clamped to the section's hidden rows.
  @discardableResult
  func scrollSection(_ kind: String, by dy: CGFloat) -> CGFloat {
    guard let s = sections.first(where: { $0.kind == kind }) else { return 0 }
    let cur = WorkboardLayout.clampScroll(scrollOffsets[kind] ?? 0, in: s)
    let next = WorkboardLayout.clampScroll(cur + dy, in: s)
    guard next != cur else { return cur }
    scrollOffsets[kind] = next
    onScroll?(kind, next)
    resetHover()
    needsDisplay = true
    return next
  }

  /// The offset a section's viewport sits at (0 when not scrolled).
  func scrollOffset(for kind: String) -> CGFloat { scrollOffsets[kind] ?? 0 }

  /// Send a section's viewport back to the top.
  func resetScroll(_ kind: String) {
    if scrollOffsets.removeValue(forKey: kind) != nil { needsDisplay = true }
  }

  override func draw(_ dirtyRect: NSRect) {
    rowHits = []
    titleHits = []
    scrollAreas = []
    // the card
    let bg = NSColor(calibratedWhite: 0.09, alpha: 0.94)
    let card = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5),
                            xRadius: WorkboardLayout.corner, yRadius: WorkboardLayout.corner)
    bg.setFill()
    card.fill()
    NSColor(white: 1, alpha: 0.14).setStroke()
    card.lineWidth = 1
    card.stroke()

    let padX = WorkboardLayout.padX
    var y = bounds.height - WorkboardLayout.padTop

    // header — title + a close ✕
    let title = "Workboard" as NSString
    let ts = title.size(withAttributes: titleAttrs)
    title.draw(at: NSPoint(x: padX, y: y - ts.height), withAttributes: titleAttrs)
    let x = ("✕" as NSString)
    let xs = x.size(withAttributes: refAttrs)
    x.draw(at: NSPoint(x: bounds.width - padX - xs.width, y: y - xs.height - 1), withAttributes: refAttrs)
    y -= WorkboardLayout.headerHeight

    if sections.isEmpty {
      ("Nothing on the board." as NSString).draw(
        at: NSPoint(x: padX, y: y - 16), withAttributes: moreAttrs)
    }

    for s in sections {
      // the whole title line is the collapse control: clicking
      // it folds the list to its title + count, or unfolds it again
      titleHits.append((
        rect: NSRect(x: 0, y: y - WorkboardLayout.sectionHeight, width: bounds.width,
                     height: WorkboardLayout.sectionHeight),
        kind: s.kind
      ))
      // section label + its dot + the disclosure mark
      let dot = NSBezierPath(ovalIn: NSRect(x: padX, y: y - 12, width: 7, height: 7))
      WorkboardLayout.color(for: s.kind).setFill()
      dot.fill()
      let heading = WorkboardLayout.heading(s) as NSString
      heading.draw(at: NSPoint(x: padX + 12, y: y - 15), withAttributes: labelAttrs)
      let hw = heading.size(withAttributes: labelAttrs).width
      // the disclosure mark beside the title: a triangle pointing
      // right while the list is folded to its title + count, down while it is open
      let tx = padX + 12 + hw + 6
      let tri = NSBezierPath()
      if s.collapsed {
        tri.move(to: NSPoint(x: tx, y: y - 5))
        tri.line(to: NSPoint(x: tx, y: y - 13))
        tri.line(to: NSPoint(x: tx + 6, y: y - 9))
      } else {
        tri.move(to: NSPoint(x: tx, y: y - 7))
        tri.line(to: NSPoint(x: tx + 7, y: y - 7))
        tri.line(to: NSPoint(x: tx + 3.5, y: y - 13))
      }
      tri.close()
      NSColor(white: 0.7, alpha: 1).setFill()
      tri.fill()
      let scrollable = WorkboardLayout.isScrollable(s)
      if scrollable {
        // the list is a `maxRows` viewport that scrolls in place —
        // no "…and N more · click to show" step. A quiet caption on the heading
        // line counts the rows above and below the viewport.
        let hint = WorkboardLayout.scrollHint(s, offset: scrollOffsets[s.kind] ?? 0) as NSString
        let hs = hint.size(withAttributes: scrollHintAttrs)
        hint.draw(
          at: NSPoint(x: bounds.width - padX - hs.width, y: y - 15),
          withAttributes: scrollHintAttrs)
      }
      y -= WorkboardLayout.sectionHeight

      let rowsH = WorkboardLayout.rowsHeight(s)
      if s.collapsed {
        // folded to the title line: title + count only, no rows drawn 
      } else if scrollable {
        // the viewport keeps the height of `maxRows` rows and
        // every row past it scrolls through the clip 
        let area = NSRect(x: 0, y: y - rowsH, width: bounds.width, height: rowsH)
        scrollAreas.append((rect: area, kind: s.kind))
        let maxOff = WorkboardLayout.maxScroll(s)
        let off = WorkboardLayout.clampScroll(scrollOffsets[s.kind] ?? 0, in: s)
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(rect: area).addClip()
        var ry = y + off
        for row in s.rows {
          drawRow(row, top: ry, clip: area)
          ry -= WorkboardLayout.rowHeight
        }
        NSGraphicsContext.restoreGraphicsState()
        // a slim thumb on the viewport's right edge says where in the list the
        // viewport sits
        if maxOff > 0 {
          let trackH = rowsH - 8
          let totalH = CGFloat(s.rows.count) * WorkboardLayout.rowHeight
          let thumbH = max(16, trackH * rowsH / totalH)
          let thumbY = (y - 4) - (trackH - thumbH) * (off / maxOff)
          NSColor(white: 1, alpha: 0.28).setFill()
          NSBezierPath(
            roundedRect: NSRect(x: bounds.width - 7, y: thumbY - thumbH, width: 3, height: thumbH),
            xRadius: 1.5, yRadius: 1.5
          ).fill()
        }
        y -= rowsH
      } else {
        for row in s.rows {
          drawRow(row, top: y)
          y -= WorkboardLayout.rowHeight
        }
      }
      y -= WorkboardLayout.sectionGap
    }

    // footer — how fresh the board is
    let stamp = updatedAt.map { "updated \($0) · \(total) item(s)" } ?? "no board yet"
    (stamp as NSString).draw(
      at: NSPoint(x: padX, y: WorkboardLayout.padBottom - 2), withAttributes: moreAttrs)
  }

  /// Draw one row whose top edge is at `top` (view coords). `clip` limits the row
  /// to a viewport: a row fully outside
  /// draws nothing, and a partly visible row's hit rect is the visible part.
  private func drawRow(_ row: WorkboardRow, top: CGFloat, clip: NSRect? = nil) {
    let rowRect = NSRect(
      x: 0, y: top - WorkboardLayout.rowHeight, width: bounds.width,
      height: WorkboardLayout.rowHeight)
    let hit: NSRect
    if let clip {
      hit = rowRect.intersection(clip)
      if hit.isNull || hit.height < 1 { return }
    } else {
      hit = rowRect
    }
    // the active (pinned) row and every row the hovered timings row belongs to
    // carry the same accent band
    if row.rowKey == activeKey || timingsHighlight?.matches(row) == true {
      let hl = NSRect(
        x: 4, y: top - WorkboardLayout.rowHeight + 1, width: bounds.width - 8,
        height: WorkboardLayout.rowHeight - 2)
      NSColor(calibratedRed: 0.38, green: 0.68, blue: 1.0, alpha: 0.22).setFill()
      NSBezierPath(roundedRect: hl, xRadius: 5, yRadius: 5).fill()
    }
    let padX = WorkboardLayout.padX
    let maxTitle = bounds.width - padX * 2 - 110
    let title = row.title as NSString
    let size = title.size(withAttributes: rowAttrs)
    let fitted: NSString
    if size.width > maxTitle {
      let cut = title.substring(to: min(title.length, Int(maxTitle / 7.0)))
      fitted = (cut + "…") as NSString
    } else {
      fitted = title
    }
    rowHits.append((rect: hit, row: row))
    fitted.draw(at: NSPoint(x: padX + 12, y: top - 15), withAttributes: rowAttrs)
    let ref = row.ref as NSString
    let rs = ref.size(withAttributes: refAttrs)
    ref.draw(at: NSPoint(x: bounds.width - padX - rs.width, y: top - 14), withAttributes: refAttrs)
  }

  // MARK: scroll 

  override func scrollWheel(with event: NSEvent) {
    let p = convert(event.locationInWindow, from: nil)
    guard let area = scrollAreas.first(where: { $0.rect.contains(p) }) else {
      super.scrollWheel(with: event)
      return
    }
    // scrollingDeltaY is positive scrolling back toward the top, so the content
    // offset moves the other way; a raw wheel notch = one row
    let dy =
      event.hasPreciseScrollingDeltas
      ? event.scrollingDeltaY : event.scrollingDeltaY * WorkboardLayout.rowHeight
    scrollSection(area.kind, by: -dy)
  }

  override func mouseDown(with event: NSEvent) {
    let p = convert(event.locationInWindow, from: nil)
    let hit = NSRect(x: bounds.width - 34, y: bounds.height - 32, width: 34, height: 32)
    if hit.contains(p) {
      onClose?()
      return
    }
    // a click on a section's TITLE line collapses/unfolds that list 
    if clickTitle(at: p) { return }
    // a click on a ROW keeps that item active: the panel pins its
    // detail floaty; a second click releases it. (The header and empty space still
    // drag the card.)
    if let rowHit = rowHits.first(where: { $0.rect.contains(p) }) {
      onActivate?(rowHit.row)
      return
    }
    // anywhere else on the card drags it — the same NSView background
    // drag the agent view and the camera view already use; without this the override
    // ate the mouseDown and the card could not be placed at all
    super.mouseDown(with: event)
  }

  // MARK: hover 

  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    if let hoverArea { removeTrackingArea(hoverArea) }
    let area = NSTrackingArea(
      rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
      owner: self, userInfo: nil)
    addTrackingArea(area)
    hoverArea = area
  }

  override func mouseMoved(with event: NSEvent) {
    // the pinned item's floaty stays: hover only drives the floaty
    // while nothing is active
    if activeKey != nil { return }
    let p = convert(event.locationInWindow, from: nil)
    let hit = rowHits.first { $0.rect.contains(p) }
    let key = hit.map { "\($0.row.kind)\u{1}\($0.row.ref)\u{1}\($0.row.title)" }
    guard key != hoverKey else { return }
    hoverKey = key
    onHover?(hit?.row, hit?.rect ?? .zero)
  }

  override func mouseExited(with event: NSEvent) {
    resetHover()
  }

  /// Drop the hover (the card moved or closed): the floaty hides and the next
  /// mouse move over the same row shows it again.
  func resetHover() {
    guard hoverKey != nil else { return }
    hoverKey = nil
    onHover?(nil, .zero)
  }
}

/// Where the wearer last put the card: `x` is the left edge and `top`
/// the TOP edge (the edge the card hangs from, so a taller board grows downward from
/// the spot he chose), in AppKit screen coordinates. Stored in
/// `<data>/workboard-panel.json`.
struct WorkboardPosition: Codable, Equatable {
  let x: Double
  let top: Double

  static let fileName = "workboard-panel.json"

  static func path(in dir: URL) -> URL { dir.appendingPathComponent(fileName) }

  static func read(in dir: URL) -> WorkboardPosition? {
    guard let data = try? Data(contentsOf: path(in: dir)),
      let p = try? JSONDecoder().decode(WorkboardPosition.self, from: data),
      p.x.isFinite, p.top.isFinite
    else { return nil }
    return p
  }

  static func write(origin: NSPoint, height: CGFloat, in dir: URL) {
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let p = WorkboardPosition(x: Double(origin.x), top: Double(origin.y + height))
    guard let data = try? JSONEncoder().encode(p) else { return }
    try? data.write(to: path(in: dir), options: .atomic)
  }
}

/// The card's placement geometry, pure so it is testable: the default
/// is centred just under the workbar; a remembered position wins, clamped so the card
/// stays reachable inside the screen's visible frame and never goes up behind the bar.
enum WorkboardPlacement {
  static let gapBelowBar: CGFloat = 6

  static func defaultOrigin(size: NSSize, screenFrame: NSRect, barFrame: NSRect) -> NSPoint {
    NSPoint(
      x: screenFrame.midX - size.width / 2,
      y: barFrame.minY - size.height - gapBelowBar)
  }

  static func resolve(
    saved: WorkboardPosition?, size: NSSize, screenFrame: NSRect, visibleFrame: NSRect,
    barFrame: NSRect
  ) -> NSPoint {
    guard let saved else {
      return defaultOrigin(size: size, screenFrame: screenFrame, barFrame: barFrame)
    }
    let maxTop = min(visibleFrame.maxY, barFrame.minY - gapBelowBar)
    // a card opened up past the room under the bar keeps its BOTTOM on screen instead of its top — otherwise the rows
    // he expanded to see fall off the screen edge
    let top: CGFloat
    if size.height > maxTop - visibleFrame.minY {
      top = visibleFrame.minY + size.height
    } else {
      top = min(max(CGFloat(saved.top), visibleFrame.minY + size.height), maxTop)
    }
    let x = min(max(CGFloat(saved.x), visibleFrame.minX), visibleFrame.maxX - size.width)
    return NSPoint(x: x, y: top - size.height)
  }
}

final class WorkboardPanel {
  private let panel: NSPanel
  private let view: WorkboardView
  private let root: URL
  private var timer: Timer?
  private let detail = WorkboardDetailPanel()
  private let log: (String) -> Void
  private var moveObserver: NSObjectProtocol?
  /// true while place() writes the frame itself — that setFrame is not a drag
  private var placing = false
  private(set) var feed: WorkboardFeed = .empty
  /// The ACTIVE item: its floaty is pinned, interactive,
  /// showing the Details | Conversation tabs.
  private(set) var active: WorkboardRow?
  /// The kinds folded to their title line;
  /// kept across the 3 s feed reload the same way `active` is.
  private(set) var collapsed: Set<String> = []
  private var detailTab: WorkboardDetailTab = .details
  private var messages: [WorkboardMessage] = []
  /// The WORKING ON run the card currently points at (hovered row, or the pinned
  /// one): the timings window marks that run's WORKING row.
  private(set) var markedRun: RunHighlight?
  /// The marked run changed (nil = no WORKING ON row is pointed at any more).
  var onMarkRun: ((RunHighlight?) -> Void)?
  /// The timings row the pointer is currently on: its matching
  /// workboard rows carry the accent band. nil = the pointer left the timings rows.
  private(set) var timingsMark: TimingsHighlight?

  init(root: URL = SkysuitPaths.root(), log: @escaping (String) -> Void = { _ in }) {
    self.root = root
    self.log = log
    let size = WorkboardLayout.size(sections: [])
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
    panel.ignoresMouseEvents = false
    panel.isMovableByWindowBackground = true
    panel.becomesKeyOnlyIfNeeded = true
    // the hover tracking (detail floaty) needs the window to deliver mouse-moved
    panel.acceptsMouseMovedEvents = true
    panel.isReleasedWhenClosed = false

    let view = WorkboardView(frame: NSRect(origin: .zero, size: size))
    panel.contentView = view
    self.panel = panel
    self.view = view
    view.onClose = { [weak self] in self?.hide() }
    // hovering a row shows its details in a floaty to the card's right
    view.onHover = { [weak self] row, rect in self?.hoverChanged(row, rect) }
    // clicking a row keeps that item active
    view.onActivate = { [weak self] row in self?.toggleActive(row) }
    // clicking a section title collapses/unfolds its list 
    view.onToggleCollapse = { [weak self] kind in self?.toggleCollapsed(kind) }
    // scrolling a section's viewport logs the offset it landed on 
    view.onScroll = { [weak self] kind, offset in
      guard let self else { return }
      self.log("workboard: scroll \(kind) \(Int(offset))")
    }
    // the pinned floaty's tabs + composer
    detail.onTab = { [weak self] tab in self?.setTab(tab) }
    detail.onCall = { [weak self] text in self?.sendCall(text) }
    // a drag moves the card away from its row — the floaty must not hang in the
    // air where the row used to be (the next mouse move re-opens it)
    moveObserver = NotificationCenter.default.addObserver(
      forName: NSWindow.didMoveNotification, object: panel, queue: .main
    ) { [weak self] _ in
      self?.view.resetHover()
      // a drag of the card ends in a move notification — that is the position to keep
      self?.rememberPosition()
    }
  }

  /// Keep the origin the wearer dragged the card to (never a programmatic place()).
  private func rememberPosition() {
    guard !placing else { return }
    let f = panel.frame
    WorkboardPosition.write(origin: f.origin, height: f.height, in: dataDir)
  }

  deinit {
    if let moveObserver { NotificationCenter.default.removeObserver(moveObserver) }
  }

  /// Tell the timings window which run the card points at.
  private func setMark(_ mark: RunHighlight?) {
    guard mark != markedRun else { return }
    markedRun = mark
    onMarkRun?(mark)
  }

  /// Tell the card which timings row is hovered: the workboard
  /// rows that run / queued thought belongs to draw the accent band.
  func setTimingsHighlight(_ item: TimingsItemDetail?) {
    let mark = TimingsHighlight(item: item)
    guard mark != timingsMark else { return }
    timingsMark = mark
    view.timingsHighlight = mark
    if let mark {
      log("workboard: highlight \(mark.label) — timings hover")
    } else {
      log("workboard: highlight cleared")
    }
  }

  /// The hovered row changed (or the pointer left the rows): place / hide the
  /// detail floaty beside the card.
  private func hoverChanged(_ row: WorkboardRow?, _ rectInView: NSRect) {
    // a pinned (active) item owns the floaty — hover never replaces it
    if active != nil { return }
    // hovering a WORKING ON row marks its run in the timings window
    setMark(row?.runHighlight)
    guard let row, let window = view.window else {
      detail.hide()
      return
    }
    let rowScreen = window.convertToScreen(view.convert(rectInView, to: nil))
    let screen =
      (panel.screen ?? NSScreen.main ?? NSScreen.screens.first)?.visibleFrame ?? rowScreen
    detail.show(row: row, rowScreen: rowScreen, cardFrame: panel.frame, screen: screen)
  }

  // MARK: active item + conversation 

  /// A row was clicked: make it active (pin its floaty) or, if it already is,
  /// release it. Clicking another row moves the active item.
  private func toggleActive(_ row: WorkboardRow) {
    if let cur = active, cur.rowKey == row.rowKey {
      deactivate()
      return
    }
    active = row
    detailTab = .details
    view.activeKey = row.rowKey
    setMark(row.runHighlight)
    messages = WorkboardConversationStore.thread(for: row.rowKey, dir: dataDir)
    refreshPinned()
    let label = row.ref.isEmpty ? row.title : row.ref
    log("workboard: active \(label)")
  }

  private func deactivate() {
    active = nil
    view.activeKey = nil
    messages = []
    detailTab = .details
    setMark(nil)
    detail.hide()
    log("workboard: active cleared")
  }

  private func setTab(_ tab: WorkboardDetailTab) {
    guard active != nil else { return }
    detailTab = tab
    refreshPinned()
  }

  /// Send the composer's text as a CALL to the agent: append it to the item's
  /// thread (the wearer's workboard sync turns every new message into an
  /// ask for the agent) and redraw.
  private func sendCall(_ text: String) {
    guard let row = active else { return }
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return }
    if WorkboardConversationStore.append(key: row.rowKey, text: trimmed, by: "user", dir: dataDir) != nil {
      let label = row.ref.isEmpty ? row.title : row.ref
      log("workboard: called the agent about \(label)")
    }
    messages = WorkboardConversationStore.thread(for: row.rowKey, dir: dataDir)
    refreshPinned()
  }

  /// Draw the pinned floaty for the active item, placed beside the card on the
  /// active row (falls back to the card's top when the row is not drawn).
  private func refreshPinned() {
    guard let row = active, let window = view.window else { return }
    let rectInView = view.rowRect(key: row.rowKey) ?? NSRect(x: 0, y: view.bounds.height - 40, width: view.bounds.width, height: 21)
    let rowScreen = window.convertToScreen(view.convert(rectInView, to: nil))
    let screen =
      (panel.screen ?? NSScreen.main ?? NSScreen.screens.first)?.visibleFrame ?? rowScreen
    detail.showPinned(
      row: row, rowScreen: rowScreen, cardFrame: panel.frame, screen: screen, tab: detailTab,
      messages: messages)
  }

  var isVisible: Bool { panel.isVisible }

  private var dataDir: URL { AgentStatusFile.dataDir(root: root) }

  /// Remember the card's shown/hidden state in
  /// `<data>/workboard-visible.json` — a restart used to hide the board every time.
  private func rememberVisible(_ visible: Bool) {
    PanelVisibility.write(
      in: dataDir, visible: visible, fileName: PanelVisibility.workboardFileName)
  }

  /// A section's title line was clicked: fold it to its title +
  /// count, or unfold it again. Collapsing sends its viewport back to the top.
  private func toggleCollapsed(_ kind: String) {
    if collapsed.contains(kind) {
      collapsed.remove(kind)
    } else {
      collapsed.insert(kind)
      view.resetScroll(kind)
    }
    reload()
    log("workboard: section \(kind) \(collapsed.contains(kind) ? "collapsed" : "expanded")")
  }

  func reload() {
    feed = WorkboardFeedFile.read(dir: dataDir)
    let sections = WorkboardLayout.build(feed, collapsed: collapsed)
    let size = WorkboardLayout.size(sections: sections)
    view.sections = sections
    view.total = feed.items.count
    let stamp = feed.at?.prefix(16).replacingOccurrences(of: "T", with: " ")
    view.updatedAt = stamp.map { String($0) }
    if panel.frame.size != size {
      place(size: size)
    }
    view.needsDisplay = true
    // the active item follows the feed (a refreshed detail, a new title); gone from
    // the board ⇒ released. Its conversation thread is re-read here too.
    if let cur = active {
      let fresh = sections.flatMap(\.rows).first { $0.rowKey == cur.rowKey }
      if let fresh {
        active = fresh
        setMark(fresh.runHighlight)
        let thread = WorkboardConversationStore.thread(for: fresh.rowKey, dir: dataDir)
        if thread != messages {
          messages = thread
        }
        refreshPinned()
      } else {
        deactivate()
      }
    }
  }

  /// The position the wearer dragged the card to when there is one;
  /// first run only: centred on the screen the bar is on, just under the workbar.
  func place(size: NSSize? = nil) {
    let screen = (panel.screen ?? NSScreen.main ?? NSScreen.screens.first)
    guard let screen else { return }
    let s = size ?? panel.frame.size
    let bar = WorkbarLayout.barFrame(for: screen)
    let saved = WorkboardPosition.read(in: dataDir)
    let origin = WorkboardPlacement.resolve(
      saved: saved, size: s, screenFrame: screen.frame, visibleFrame: screen.visibleFrame,
      barFrame: bar)
    placing = true
    panel.setFrame(NSRect(origin: origin, size: s), display: true)
    placing = false
    view.frame = NSRect(origin: .zero, size: s)
    let at = "\(Int(origin.x)),\(Int(origin.y + s.height))"
    log("workboard: placed at \(at) \(saved == nil ? "default" : "remembered")")
  }

  func show() {
    reload()
    place()
    panel.orderFrontRegardless()
    rememberVisible(true)
    timer?.invalidate()
    timer = Timer.scheduledTimer(withTimeInterval: 3.0, repeats: true) { [weak self] _ in
      self?.reload()
    }
    RunLoop.main.add(timer!, forMode: .common)
  }

  func hide() {
    timer?.invalidate()
    timer = nil
    if active != nil {
      active = nil
      view.activeKey = nil
      messages = []
      detailTab = .details
    }
    setMark(nil)
    view.resetHover()
    detail.hide()
    panel.orderOut(nil)
    rememberVisible(false)
  }

  func toggle() {
    if isVisible { hide() } else { show() }
  }
}
