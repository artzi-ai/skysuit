import AppKit

enum TranscriptLayout {
  static let width: CGFloat = 420
  static var bubbleHeight: CGFloat {
    MuteBubblePanel.currentSlotWidth()
  }
  static let gapBelowBubble: CGFloat = 6
  static let ringOverhang: CGFloat = 0.30
  static var topOffset: CGFloat {
    let screen = NSScreen.main ?? NSScreen.screens.first
    let inset = screen.map { MuteBubblePanel.liveTopInset(for: $0) } ?? 0
    return inset + bubbleHeight + ringOverhang * bubbleHeight / 2 + gapBelowBubble + WorkingChipLayout.reservedHeight
  }
  static let entryTTL: TimeInterval = 10
  static let relationGrace: TimeInterval = 12
  static let spokenGrace: TimeInterval = 15
  static let fadeOut: TimeInterval = 2.5
  static let rowGap: CGFloat = 6
  static let liveGap: CGFloat = 16
  static let padding: CGFloat = 9
  static let barWidth: CGFloat = 4
  static let barGap: CGFloat = 6
  static let speakerHeight: CGFloat = 14
  static let captionLineHeight: CGFloat = 16
  static let replaySize: CGFloat = 16
  static let replayHit: CGFloat = 24
  static let replayGap: CGFloat = 6

  static func replayable(_ entry: TranscriptEntry) -> Bool {
    entry.interim != true
  }

  static func replayIconRect(in row: NSRect) -> NSRect {
    NSRect(
      x: row.maxX - padding - replaySize,
      y: row.maxY - padding - replaySize,
      width: replaySize,
      height: replaySize
    )
  }

  static func replayHitRect(in row: NSRect) -> NSRect {
    let icon = replayIconRect(in: row)
    let grow = (replayHit - replaySize) / 2
    return icon.insetBy(dx: -grow, dy: -grow)
  }

  static let ackSize: CGFloat = 16
  static let ackHit: CGFloat = 24
  static let ackGap: CGFloat = 2

  static func ackable(_ entry: TranscriptEntry) -> Bool {
    replayable(entry)
  }

  static func ackHitRect(in row: NSRect) -> NSRect {
    let r = replayHitRect(in: row)
    return NSRect(x: r.minX - ackGap - ackHit, y: r.minY, width: ackHit, height: ackHit)
  }

  static func ackIconRect(in row: NSRect) -> NSRect {
    let hit = ackHitRect(in: row)
    let grow = (ackHit - ackSize) / 2
    return hit.insetBy(dx: grow, dy: grow)
  }

  static func clearHitRect(in row: NSRect) -> NSRect {
    let a = ackHitRect(in: row)
    return NSRect(x: a.minX - ackGap - ackHit, y: a.minY, width: ackHit, height: ackHit)
  }

  static func clearIconRect(in row: NSRect) -> NSRect {
    let hit = clearHitRect(in: row)
    let grow = (ackHit - ackSize) / 2
    return hit.insetBy(dx: grow, dy: grow)
  }

  static func tagRightEdge(row: NSRect, acknowledged: Bool = false) -> CGFloat {
    let leftmost = acknowledged ? clearHitRect(in: row).minX : ackHitRect(in: row).minX
    return leftmost - replayGap
  }

  static let contextWidth: CGFloat = 300
  static let contextGap: CGFloat = 10
  static let contextPadding: CGFloat = 9

  static func leftContextOffset(for entries: [TranscriptEntry], history: [TranscriptEntry] = []) -> CGFloat {
    entries.contains { !TranscriptFeed.askedMessages($0, in: entries, history: history).isEmpty }
      ? contextWidth + contextGap : 0
  }

  static func contextCardRect(for row: NSRect) -> NSRect {
    NSRect(x: 0, y: row.minY, width: contextWidth, height: row.height)
  }

  static func contexts(
    for entries: [TranscriptEntry], history: [TranscriptEntry] = []
  ) -> [String: [TranscriptEntry]] {
    var out: [String: [TranscriptEntry]] = [:]
    for entry in entries {
      let cause = TranscriptFeed.askedMessages(entry, in: entries, history: history)
      if !cause.isEmpty { out[entryKey(entry)] = cause }
    }
    return out
  }

  static func contextCardHeight(_ asked: [TranscriptEntry]) -> CGFloat {
    guard !asked.isEmpty else { return 0 }
    let pad = contextPadding
    let textW = contextWidth - pad * 2
    let tagAttrs: [NSAttributedString.Key: Any] = [.font: speakerFont()]
    let idAttrs: [NSAttributedString.Key: Any] = [.font: idFont()]
    let textAttrs: [NSAttributedString.Key: Any] = [
      .font: contextFont(), .paragraphStyle: captionStyle(),
    ]
    var h = pad + ("ASKED" as NSString).size(withAttributes: tagAttrs).height + 4
    for (i, m) in asked.enumerated() {
      if i > 0 { h += 4 }
      h += ("#123456" as NSString).size(withAttributes: idAttrs).height + 2
      let text = normalise(m.text) as NSString
      h += ceil(text.boundingRect(
        with: NSSize(width: textW, height: .greatestFiniteMagnitude),
        options: [.usesLineFragmentOrigin], attributes: textAttrs
      ).height)
    }
    return h + pad
  }

  static func drawReplayGlyph(in ctx: CGContext, rect: CGRect, color: NSColor) {
    guard rect.width > 0, rect.height > 0 else { return }
    func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
      CGPoint(x: rect.minX + x / 16 * rect.width, y: rect.minY + y / 16 * rect.height)
    }
    ctx.saveGState()
    ctx.setFillColor(color.cgColor)
    ctx.setStrokeColor(color.cgColor)
    let box = CGRect(
      x: pt(0, 0).x, y: pt(0, 6).y,
      width: 4 / 16 * rect.width, height: 4 / 16 * rect.height
    )
    ctx.fill(box)
    let cone = CGMutablePath()
    cone.move(to: pt(3.5, 6))
    cone.addLine(to: pt(8, 1.5))
    cone.addLine(to: pt(8, 14.5))
    cone.addLine(to: pt(3.5, 10))
    cone.closeSubpath()
    ctx.addPath(cone)
    ctx.fillPath()
    let centre = pt(8.5, 8)
    ctx.setLineWidth(max(1, rect.width * 0.075))
    ctx.setLineCap(.round)
    for radius in [CGFloat(3), CGFloat(5.5)] {
      let r = radius / 16 * rect.width
      ctx.addArc(center: centre, radius: r, startAngle: -0.75, endAngle: 0.75, clockwise: false)
      ctx.strokePath()
    }
    ctx.restoreGState()
  }

  static func drawPauseGlyph(in ctx: CGContext, rect: CGRect, color: NSColor) {
    guard rect.width > 0, rect.height > 0 else { return }
    func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
      CGPoint(x: rect.minX + x / 16 * rect.width, y: rect.minY + y / 16 * rect.height)
    }
    ctx.saveGState()
    ctx.setFillColor(color.cgColor)
    let w = 4.0 / 16 * rect.width
    let h = 11.0 / 16 * rect.height
    let top = pt(0, 13.5).y
    for x0 in [CGFloat(4), CGFloat(12)] {
      let r = CGRect(x: pt(x0, 0).x - w / 2, y: top - h, width: w, height: h)
      ctx.addPath(CGPath(roundedRect: r, cornerWidth: w / 2, cornerHeight: w / 2, transform: nil))
      ctx.fillPath()
    }
    ctx.restoreGState()
  }

  static func drawPlayGlyph(in ctx: CGContext, rect: CGRect, color: NSColor) {
    guard rect.width > 0, rect.height > 0 else { return }
    func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
      CGPoint(x: rect.minX + x / 16 * rect.width, y: rect.minY + y / 16 * rect.height)
    }
    ctx.saveGState()
    ctx.setFillColor(color.cgColor)
    let tri = CGMutablePath()
    tri.move(to: pt(4.5, 13.5))
    tri.addLine(to: pt(13.5, 8))
    tri.addLine(to: pt(4.5, 2.5))
    tri.closeSubpath()
    ctx.addPath(tri)
    ctx.fillPath()
    ctx.restoreGState()
  }

  static func drawAckGlyph(in ctx: CGContext, rect: CGRect, color: NSColor) {
    guard rect.width > 0, rect.height > 0 else { return }
    func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
      CGPoint(x: rect.minX + x / 16 * rect.width, y: rect.minY + y / 16 * rect.height)
    }
    ctx.saveGState()
    ctx.setStrokeColor(color.cgColor)
    ctx.setLineWidth(max(1, rect.width * 0.11))
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.move(to: pt(3.2, 8.4))
    ctx.addLine(to: pt(6.6, 5.0))
    ctx.addLine(to: pt(12.8, 11.6))
    ctx.strokePath()
    ctx.restoreGState()
  }

  static func drawClearGlyph(in ctx: CGContext, rect: CGRect, color: NSColor) {
    guard rect.width > 0, rect.height > 0 else { return }
    func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
      CGPoint(x: rect.minX + x / 16 * rect.width, y: rect.minY + y / 16 * rect.height)
    }
    ctx.saveGState()
    ctx.setStrokeColor(color.cgColor)
    ctx.setLineWidth(max(1, rect.width * 0.11))
    ctx.setLineCap(.round)
    ctx.move(to: pt(4.2, 4.2))
    ctx.addLine(to: pt(11.8, 11.8))
    ctx.move(to: pt(11.8, 4.2))
    ctx.addLine(to: pt(4.2, 11.8))
    ctx.strokePath()
    ctx.restoreGState()
  }
  static func speakerFont() -> NSFont { .systemFont(ofSize: 11, weight: .semibold) }
  static func captionFont() -> NSFont { .systemFont(ofSize: 13) }
  static func contextFont() -> NSFont { .systemFont(ofSize: 11) }
  static func idFont() -> NSFont { SkysuitFont.monospaced(10, weight: .regular) }

  static func captionWidth(width: CGFloat) -> CGFloat {
    width - padding * 2 - barWidth - barGap
  }

  static func normalise(_ text: String) -> String {
    text.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
  }

  static func caption(_ entry: TranscriptEntry) -> String {
    if let kind = TranscriptFeed.eventKind(entry) { return "*\(kind)*" }
    return normalise(entry.text)
  }

  static func eventFont() -> NSFont {
    let base = NSFont.systemFont(ofSize: 13)
    let desc = base.fontDescriptor.withSymbolicTraits(.italic)
    return NSFont(descriptor: desc, size: 13) ?? base
  }

  static func shown(
    _ entries: [TranscriptEntry], now: Date = Date(), relations: [Relation] = []
  ) -> [TranscriptEntry] {
    let visible = entries.filter { !TranscriptFeed.isEcho($0) }
    var live: [TranscriptEntry] = []
    for entry in visible where entry.interim == true {
      if let i = live.firstIndex(where: { $0.sourceId == entry.sourceId }) {
        if entry.startedAt > live[i].startedAt { live[i] = entry }
      } else {
        live.append(entry)
      }
    }
    let closedAll = visible.filter { $0.interim != true }
    var closed = closedAll.filter { onScreen($0, now: now, relations: relations) }
    if closed.count > 1 {
      closed.sort {
        if $0.startedAt != $1.startedAt { return $0.startedAt < $1.startedAt }
        return $0.at < $1.at
      }
    }
    return live + closed
  }

  static func onScreen(
    _ entry: TranscriptEntry, now: Date, relations: [Relation] = []
  ) -> Bool {
    if TranscriptFeed.speechPending(entry, now: now) { return true }
    guard let exp = visibleUntil(entry, relations: relations) else { return false }
    return now < exp
  }

  static func relationKeepUntil(_ entry: TranscriptEntry, relations: [Relation]) -> Date? {
    guard !relations.isEmpty else { return nil }
    let id = TranscriptFeed.messageId(entry)
    var best: Date?
    for r in relations where r.from == id || r.to == id {
      guard let at = TranscriptFeed.instant(r.at) else { continue }
      let until = at.addingTimeInterval(relationGrace)
      if best == nil || until > best! { best = until }
    }
    return best
  }

  static func visibleUntil(
    _ entry: TranscriptEntry, relations: [Relation] = []
  ) -> Date? {
    let own = expiry(entry)
    let keep = relationKeepUntil(entry, relations: relations)
    switch (own, keep) {
    case let (a?, b?): return max(a, b)
    case let (a?, nil): return a
    case let (nil, b?): return b
    default: return nil
    }
  }

  static func expiry(_ entry: TranscriptEntry) -> Date? {
    guard let end = TranscriptFeed.endedInstant(entry) else { return nil }
    let grace = TranscriptFeed.isSpokenAgent(entry) ? spokenGrace : 0
    // The clock runs from the later of the utterance's end and its ARRIVAL (`at`
    // is the write instant): whisper on a slow machine delivers a final long after
    // the speech ended (the clean VM: 28–103 s), and a row that expired before it
    // was ever drawn can never be shown.
    let arrival = TranscriptFeed.instant(entry.at) ?? end
    return max(end, arrival).addingTimeInterval(entryTTL + grace)
  }

  static func rowAlpha(
    _ entry: TranscriptEntry, now: Date, relations: [Relation] = []
  ) -> CGFloat {
    guard entry.interim != true, !TranscriptFeed.speechPending(entry, now: now),
      let exp = visibleUntil(entry, relations: relations)
    else { return 1 }
    let left = exp.timeIntervalSince(now)
    if left >= fadeOut { return 1 }
    if left <= 0 { return 0 }
    return CGFloat(left / fadeOut)
  }

  static func nextEvent(
    _ entries: [TranscriptEntry], now: Date, relations: [Relation] = []
  ) -> Date? {
    var best: Date?
    for entry in entries where entry.interim != true && !TranscriptFeed.isEcho(entry) {
      if TranscriptFeed.speechPending(entry, now: now) { continue }
      guard let exp = visibleUntil(entry, relations: relations) else { continue }
      let fadeStart = exp.addingTimeInterval(-fadeOut)
      for moment in [fadeStart, exp] where moment > now {
        if let b = best {
          if moment < b { best = moment }
        } else {
          best = moment
        }
      }
    }
    return best
  }

  static func accented(_ entry: TranscriptEntry) -> Bool {
    if TranscriptFeed.isEvent(entry) { return false }
    if TranscriptFeed.acknowledged(entry) { return false }
    return TranscriptFeed.willAct(entry) || entry.interim == true
  }

  static func otherSource(_ entry: TranscriptEntry) -> Bool {
    TranscriptFeed.otherSource(entry)
  }

  static func ownMic(_ entry: TranscriptEntry) -> Bool {
    TranscriptFeed.isMic(entry)
  }

  static func textOnly(_ entry: TranscriptEntry) -> Bool {
    TranscriptFeed.isTextOnly(entry)
  }

  static func rowFills(act: Bool, other: Bool = false, mic: Bool = false, textOnly: Bool = false, event: Bool = false, look: SkinLook) -> [NSColor] {
    if event { return [look.surface] }
    if act { return [look.surface, look.accentSoft] }
    if textOnly { return [look.surface, look.accent.withAlphaComponent(0.08)] }
    if other { return [look.surface, look.inkDim.withAlphaComponent(0.14)] }
    if mic { return [look.surface, look.ink.withAlphaComponent(0.10)] }
    return [look.surface]
  }

  static func captionStyle(rtl: Bool = false) -> NSParagraphStyle {
    let style = NSMutableParagraphStyle()
    style.lineBreakMode = .byWordWrapping
    if rtl {
      style.baseWritingDirection = .rightToLeft
      style.alignment = .right
    }
    return style
  }

  struct CaptionWord: Equatable {
    let text: String
    let x: CGFloat
    let line: Int
  }

  static func layoutWords(_ text: String, width: CGFloat) -> [CaptionWord] {
    let attrs: [NSAttributedString.Key: Any] = [.font: captionFont()]
    let space = (" " as NSString).size(withAttributes: attrs).width
    var x: CGFloat = 0
    var line = 0
    var out: [CaptionWord] = []
    for token in text.split(whereSeparator: { $0.isWhitespace }) {
      let word = String(token)
      let w = (word as NSString).size(withAttributes: attrs).width
      if x > 0 && x + w > width {
        line += 1
        x = 0
      }
      out.append(CaptionWord(text: word, x: x, line: line))
      x += w + space
    }
    return out
  }

  static func entryKey(_ entry: TranscriptEntry) -> String {
    "\(entry.startedAt)|\(entry.sourceId)"
  }

  static func captionHeight(_ entry: TranscriptEntry, width: CGFloat) -> CGFloat {
    let words = layoutWords(caption(entry), width: captionWidth(width: width))
    let lines = max(1, (words.last?.line ?? 0) + 1)
    return CGFloat(lines) * captionLineHeight
  }

  static func rowHeight(
    _ entry: TranscriptEntry, width: CGFloat, context: [TranscriptEntry] = []
  ) -> CGFloat {
    let own = padding + speakerHeight + captionHeight(entry, width: width) + padding
    guard TranscriptFeed.isAgent(entry), !context.isEmpty else { return own }
    return max(own, contextCardHeight(context))
  }

  static func rowOffsets(
    _ entries: [TranscriptEntry], width: CGFloat,
    contexts: [String: [TranscriptEntry]] = [:]
  ) -> [CGFloat] {
    var offsets: [CGFloat] = []
    var y: CGFloat = 0
    var prevLive = false
    for (i, entry) in entries.enumerated() {
      let live = entry.interim == true
      if i > 0 {
        y += rowGap
        if prevLive && !live { y += liveGap }
      }
      offsets.append(y)
      y += rowHeight(entry, width: width, context: contexts[entryKey(entry)] ?? [])
      prevLive = live
    }
    return offsets
  }

  static func height(
    for entries: [TranscriptEntry], width: CGFloat,
    contexts: [String: [TranscriptEntry]] = [:]
  ) -> CGFloat {
    guard !entries.isEmpty else { return 0 }
    let offsets = rowOffsets(entries, width: width, contexts: contexts)
    let last = entries.count - 1
    return offsets[last] + rowHeight(
      entries[last], width: width, context: contexts[entryKey(entries[last])] ?? [])
  }

  static func fitted(
    _ entries: [TranscriptEntry], width: CGFloat, history: [TranscriptEntry], maxHeight: CGFloat
  ) -> [TranscriptEntry] {
    var rows = entries
    while rows.contains(where: { $0.interim != true }) {
      let ctx = contexts(for: rows, history: history)
      if height(for: rows, width: width, contexts: ctx) <= maxHeight { break }
      guard let i = rows.firstIndex(where: { $0.interim != true }) else { break }
      rows.remove(at: i)
    }
    return rows
  }
}

final class TranscriptPanel {
  static let anchorFileName = "transcript-panel.json"
  private let panel: NSPanel
  private let view: TranscriptView
  private let root: URL
  private(set) var anchor: PanelAnchor?
  private var lastExtra: CGFloat = 0
  private var lastEntries: [TranscriptEntry] = []
  private var lastHistory: [TranscriptEntry] = []
  private var lastReactions: [String: Reaction] = [:]
  private var lastRelations: [Relation] = []
  private(set) var suppressed = false
  private var expiryTimer: Timer?
  var onReplay: ((TranscriptEntry) -> Void)?
  var onAcknowledge: ((TranscriptEntry) -> Void)?
  var onClearAcknowledged: ((TranscriptEntry) -> Void)?
  var onTogglePause: (() -> Void)?
  var log: ((String) -> Void)?
  private var lastReplayCount: Int?
  private var speechKey: String?
  private var speechPaused = false
  private var rowRects: [String: NSRect] = [:]
  private var replayButtons: [String: ReplayButtonPanel] = [:]
  private var ackButtons: [String: MarkButtonPanel] = [:]
  private var clearButtons: [String: MarkButtonPanel] = [:]
  private var replayEntries: [String: TranscriptEntry] = [:]

  init(root: URL = SkysuitPaths.root()) {
    self.root = root
    let screen = NSScreen.main ?? NSScreen.screens[0]
    let vis = screen.visibleFrame
    let size = NSSize(width: TranscriptLayout.width, height: 10)
    let saved = PanelAnchor.read(dir: AgentStatusFile.dataDir(root: root), fileName: Self.anchorFileName)
    anchor = saved
    let origin = saved.map {
      $0.clamped(size: size, screen: screen.frame).frame(size: size).origin
    } ?? NSPoint(x: vis.midX - size.width / 2, y: vis.maxY - TranscriptLayout.topOffset - size.height)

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
    panel.ignoresMouseEvents = false
    panel.isMovableByWindowBackground = false
    panel.becomesKeyOnlyIfNeeded = true

    let view = TranscriptView(frame: NSRect(origin: .zero, size: size))
    panel.contentView = view
    self.panel = panel
    self.view = view
    view.onMoved = { [weak self] in self?.followDraggedFrame() }
    view.onDragged = { [weak self] in self?.saveAnchor() }
    view.onClickAt = { [weak self] point in self?.rowClicked(at: point) }
  }

  private func followDraggedFrame() {
    anchor = PanelAnchor(x: Double(panel.frame.minX + lastExtra), top: Double(panel.frame.maxY))
  }

  private func saveAnchor() {
    followDraggedFrame()
    guard let anchor else { return }
    PanelAnchor.write(anchor, dir: AgentStatusFile.dataDir(root: root), fileName: Self.anchorFileName)
  }

  private func anchoredFrame(size: NSSize, extra: CGFloat, screen: NSScreen, vis: NSRect) -> NSRect {
    if let anchor {
      let whole = PanelAnchor(x: anchor.x - Double(extra), top: anchor.top)
      return whole.clamped(size: size, screen: screen.frame).frame(size: size)
    }
    return NSRect(
      origin: NSPoint(
        x: vis.midX - TranscriptLayout.width / 2 - extra,
        y: vis.maxY - TranscriptLayout.topOffset - size.height),
      size: size)
  }

  var frame: NSRect { panel.frame }

  func apply(look: SkinLook) {
    view.look = look
    for button in replayButtons.values { button.apply(look: look) }
    for button in ackButtons.values { button.apply(look: look) }
    for button in clearButtons.values { button.apply(look: look) }
  }

  func setKaraoke(key: String, timing: KaraokeTiming?) {
    if Thread.isMainThread {
      view.setKaraoke(key: key, timing: timing)
    } else {
      DispatchQueue.main.async { [weak self] in self?.view.setKaraoke(key: key, timing: timing) }
    }
  }

  func setSpeechState(key: String?, paused: Bool) {
    if Thread.isMainThread {
      applySpeechState(key: key, paused: paused)
    } else {
      DispatchQueue.main.async { [weak self] in self?.applySpeechState(key: key, paused: paused) }
    }
  }

  private func applySpeechState(key: String?, paused: Bool) {
    speechKey = key
    speechPaused = paused
    for (rowKey, button) in replayButtons {
      button.setMode(Self.buttonMode(row: rowKey, speaking: key, paused: paused), look: view.look)
    }
  }

  static func buttonMode(row: String, speaking: String?, paused: Bool) -> ReplayButtonMode {
    guard let speaking, row == speaking else { return .replay }
    return paused ? .play : .pause
  }

  static func clickedRow(at point: NSPoint, rows: [String: NSRect]) -> String? {
    for (key, rect) in rows where rect.contains(point) { return key }
    return nil
  }

  private func rowClicked(at point: NSPoint) {
    guard let key = speechKey,
      let hit = Self.clickedRow(at: point, rows: rowRects), hit == key
    else { return }
    onTogglePause?()
  }

  func render(
    _ entries: [TranscriptEntry], history: [TranscriptEntry] = [],
    reactions: [String: Reaction] = [:], relations: [Relation] = [],
    now: Date = Date()
  ) {
    lastEntries = entries
    lastHistory = history
    lastReactions = reactions
    lastRelations = relations
    guard !suppressed else {
      panel.orderOut(nil)
      hideReplayButtons()
      return
    }
    let screen = NSScreen.main ?? NSScreen.screens[0]
    let vis = screen.visibleFrame
    let maxHeight = anchor.map { CGFloat($0.top) - screen.frame.minY - 8 }
      ?? (vis.height - TranscriptLayout.topOffset - 8)
    let shown = TranscriptLayout.fitted(
      TranscriptLayout.shown(entries, now: now, relations: relations),
      width: TranscriptLayout.width, history: history,
      maxHeight: max(40, maxHeight)
    )
    view.setEntries(shown, history: history, reactions: reactions, relations: relations)
    scheduleExpiry(shown, now: now)
    guard !shown.isEmpty else {
      panel.orderOut(nil)
      hideReplayButtons()
      return
    }
    let contexts = TranscriptLayout.contexts(for: shown, history: history)
    let extra = contexts.isEmpty ? 0 : TranscriptLayout.contextWidth + TranscriptLayout.contextGap
    lastExtra = extra
    let height = TranscriptLayout.height(for: shown, width: TranscriptLayout.width, contexts: contexts)
    let size = NSSize(width: TranscriptLayout.width + extra, height: max(1, height))
    panel.setFrame(anchoredFrame(size: size, extra: extra, screen: screen, vis: vis), display: true)
    view.frame = NSRect(origin: .zero, size: size)
    panel.orderFrontRegardless()
    view.needsDisplay = true
    syncReplayButtons(shown, now: now)
  }

  private func syncReplayButtons(_ shown: [TranscriptEntry], now: Date) {
    let width = TranscriptLayout.width
    let contexts = TranscriptLayout.contexts(for: shown, history: lastHistory)
    let extra = contexts.isEmpty ? 0 : TranscriptLayout.contextWidth + TranscriptLayout.contextGap
    let total = TranscriptLayout.height(for: shown, width: width, contexts: contexts)
    let offsets = TranscriptLayout.rowOffsets(shown, width: width, contexts: contexts)
    var alive = Set<String>()
    var aliveClear = Set<String>()
    var rects: [String: NSRect] = [:]
    for (i, entry) in shown.enumerated() {
      let key = TranscriptLayout.entryKey(entry)
      let rowHeight = TranscriptLayout.rowHeight(entry, width: width, context: contexts[key] ?? [])
      let row = NSRect(x: extra, y: total - offsets[i] - rowHeight, width: width, height: rowHeight)
      rects[key] = row
      guard TranscriptLayout.replayable(entry) else { continue }
      alive.insert(key)
      let local = TranscriptLayout.replayHitRect(in: row)
      let screenRect = panel.convertToScreen(view.convert(local, to: nil))
      let button: ReplayButtonPanel
      if let existing = replayButtons[key] {
        button = existing
      } else {
        button = ReplayButtonPanel { [weak self] in
          guard let self, let tapped = self.replayEntries[key] else { return }
          if self.speechKey == key {
            self.onTogglePause?()
          } else {
            self.onReplay?(tapped)
          }
        }
        replayButtons[key] = button
      }
      replayEntries[key] = entry
      button.setMode(
        Self.buttonMode(row: key, speaking: speechKey, paused: speechPaused), look: view.look)
      let alpha = TranscriptLayout.rowAlpha(entry, now: now)
      button.place(screenRect, look: view.look, alpha: alpha)

      let acked = TranscriptFeed.acknowledged(entry)
      let ackScreen = panel.convertToScreen(view.convert(TranscriptLayout.ackHitRect(in: row), to: nil))
      let ackButton: MarkButtonPanel
      if let existing = ackButtons[key] {
        ackButton = existing
      } else {
        ackButton = MarkButtonPanel(kind: .acknowledge) { [weak self] in
          guard let self, let tapped = self.replayEntries[key] else { return }
          self.onAcknowledge?(tapped)
        }
        ackButtons[key] = ackButton
      }
      ackButton.setAcknowledged(acked)
      ackButton.place(ackScreen, look: view.look, alpha: alpha)
      if acked {
        aliveClear.insert(key)
        let clearScreen = panel.convertToScreen(view.convert(TranscriptLayout.clearHitRect(in: row), to: nil))
        let clearButton: MarkButtonPanel
        if let existing = clearButtons[key] {
          clearButton = existing
        } else {
          clearButton = MarkButtonPanel(kind: .clear) { [weak self] in
            guard let self, let tapped = self.replayEntries[key] else { return }
            self.onClearAcknowledged?(tapped)
          }
          clearButtons[key] = clearButton
        }
        clearButton.place(clearScreen, look: view.look, alpha: alpha)
      }
    }
    rowRects = rects
    for (key, button) in replayButtons where !alive.contains(key) {
      button.hide()
      replayButtons.removeValue(forKey: key)
      replayEntries.removeValue(forKey: key)
    }
    for (key, button) in ackButtons where !alive.contains(key) {
      button.hide()
      ackButtons.removeValue(forKey: key)
    }
    for (key, button) in clearButtons where !aliveClear.contains(key) {
      button.hide()
      clearButtons.removeValue(forKey: key)
    }
    if lastReplayCount != alive.count {
      lastReplayCount = alive.count
      log?("transcript: \(alive.count) replay speaker(s) — click a row's speaker to repeat its line")
    }
  }

  private func hideReplayButtons() {
    for button in replayButtons.values { button.hide() }
    replayButtons.removeAll()
    for button in ackButtons.values { button.hide() }
    ackButtons.removeAll()
    for button in clearButtons.values { button.hide() }
    clearButtons.removeAll()
    replayEntries.removeAll()
    rowRects.removeAll()
    if lastReplayCount != 0 {
      lastReplayCount = 0
      log?("transcript: 0 replay speaker(s)")
    }
  }

  var isVisible: Bool { panel.isVisible }

  func setSuppressed(_ on: Bool) {
    suppressed = on
    if on {
      panel.orderOut(nil)
      hideReplayButtons()
    } else {
      render(lastEntries, history: lastHistory, reactions: lastReactions, relations: lastRelations)
    }
  }

  func reflow() {
    guard !suppressed else { return }
    render(lastEntries, history: lastHistory, reactions: lastReactions, relations: lastRelations)
  }

  private func scheduleExpiry(_ entries: [TranscriptEntry], now: Date) {
    expiryTimer?.invalidate()
    expiryTimer = nil
    guard let next = TranscriptLayout.nextEvent(entries, now: now, relations: lastRelations) else { return }
    let timer = Timer(timeInterval: max(0.05, next.timeIntervalSince(now)), repeats: false) { [weak self] _ in
      guard let self else { return }
      self.render(self.lastEntries, history: self.lastHistory, reactions: self.lastReactions, relations: self.lastRelations)
    }
    RunLoop.main.add(timer, forMode: .common)
    expiryTimer = timer
  }
}

final class TranscriptView: DraggablePanelView {
  var entries: [TranscriptEntry] = []
  var look = SkinLook(skin: nil) {
    didSet {
      tracks.removeAll()
      stopTicker()
      setEntries(entries)
    }
  }

  private struct Track {
    var text: String
    var tokens: [String]
    var starts: [Double]
    var revealBase: Int
    var revealAt: Double
  }
  private var tracks: [String: Track] = [:]
  private var askedByRow: [String: [TranscriptEntry]] = [:]
  private var reactionsByRow: [String: Reaction] = [:]
  private var relations: [Relation] = []
  private var relationsByRow: [String: [Relation]] = [:]
  private var ticker: Timer?
  private var karaoke: [String: KaraokeTiming] = [:]
  var clock: () -> Date = Date.init

  func setKaraoke(key: String, timing: KaraokeTiming?) {
    if let timing { karaoke[key] = timing } else { karaoke.removeValue(forKey: key) }
    needsDisplay = true
    ensureTicker(ink: TranscriptInk.from(look), now: CACurrentMediaTime())
  }

  private func karaokeActive(at now: Double) -> Bool {
    karaoke.values.contains { timing in
      guard let elapsed = timing.elapsedMs() else { return true }
      return elapsed < Double(timing.durationMs)
    }
  }

  private struct Move {
    let from: CGFloat
    let at: Double
  }
  private var moves: [String: Move] = [:]
  private var lastRows: [String: (offset: CGFloat, live: Bool)] = [:]
  static let moveMs: Double = 280

  func setEntries(
    _ entries: [TranscriptEntry], history: [TranscriptEntry] = [],
    reactions: [String: Reaction] = [:],
    relations: [Relation] = [],
    now: Double = CACurrentMediaTime()
  ) {
    self.entries = entries
    reactionsByRow = reactions
    self.relations = relations
    relationsByRow = RelationStore.outgoingByRow(entries, relations: relations)
    let asked = TranscriptLayout.contexts(for: entries, history: history)
    askedByRow = asked
    let width = TranscriptLayout.width
    let offsets = TranscriptLayout.rowOffsets(entries, width: width, contexts: asked)
    let ink = TranscriptInk.from(look)

    var settled: Set<String> = []
    var nextRows: [String: (offset: CGFloat, live: Bool)] = [:]
    for (i, entry) in entries.enumerated() {
      let key = TranscriptLayout.entryKey(entry)
      let live = entry.interim == true
      nextRows[key] = (offsets[i], live)
      if let prev = lastRows[key], prev.live, !live { settled.insert(key) }
    }
    if !settled.isEmpty {
      for (key, row) in nextRows {
        if let prev = lastRows[key], abs(prev.offset - row.offset) > 0.5 {
          moves[key] = Move(from: prev.offset, at: now)
        }
      }
    }
    lastRows = nextRows
    moves = moves.filter { now < $0.value.at + Self.moveMs / 1000 }

    var alive = Set<String>()
    for entry in entries { alive.insert(TranscriptLayout.entryKey(entry)) }
    karaoke = karaoke.filter { alive.contains($0.key) }
    guard ink.effect != .plain else {
      tracks.removeAll()
      stopTicker()
      if !moves.isEmpty || karaokeActive(at: now) { ensureTicker(ink: ink, now: now) }
      needsDisplay = true
      return
    }
    for entry in entries {
      let key = TranscriptLayout.entryKey(entry)
      alive.insert(key)
      let text = TranscriptLayout.caption(entry)
      if var track = tracks[key] {
        if settled.contains(key) {
          track.text = text
          track.tokens = TranscriptInkMath.words(text)
          if ink.effect == .typewriter {
            track.revealBase = text.count
            track.revealAt = now
          } else {
            track.starts = Array(repeating: now - ink.fadeMs / 1000 - 1, count: track.tokens.count)
          }
          tracks[key] = track
          continue
        }
        guard track.text != text else { continue }
        switch ink.effect {
        case .morph:
          let newTokens = TranscriptInkMath.words(text)
          track.starts = TranscriptInkMath.morphStarts(
            oldTokens: track.tokens, oldStarts: track.starts,
            newTokens: newTokens, now: now, wordMs: ink.wordMs
          )
          track.tokens = newTokens
        case .typewriter:
          if !text.hasPrefix(track.text) {
            track.revealBase = TranscriptInkMath.commonPrefix(track.text, text)
            track.revealAt = now
          }
        case .plain:
          break
        }
        track.text = text
        tracks[key] = track
      } else {
        let tokens = TranscriptInkMath.words(text)
        var track = Track(text: text, tokens: tokens, starts: [], revealBase: 0, revealAt: now)
        if ink.effect == .morph {
          track.starts = tokens.indices.map { now + Double($0) * ink.wordMs / 1000 }
        } else {
          track.starts = Array(repeating: now, count: tokens.count)
        }
        tracks[key] = track
      }
    }
    tracks = tracks.filter { alive.contains($0.key) }
    needsDisplay = true
    ensureTicker(ink: ink, now: now)
  }

  private func ensureTicker(ink: TranscriptInk, now: Double) {
    guard ticker == nil, isAnimating(ink: ink, now: now) else { return }
    let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in self?.tick() }
    RunLoop.main.add(timer, forMode: .common)
    ticker = timer
  }

  private func stopTicker() {
    ticker?.invalidate()
    ticker = nil
  }

  private func tick() {
    let ink = TranscriptInk.from(look)
    let now = CACurrentMediaTime()
    moves = moves.filter { now < $0.value.at + Self.moveMs / 1000 }
    needsDisplay = true
    if !isAnimating(ink: ink, now: now) { stopTicker() }
  }

  func isAnimating(ink: TranscriptInk, now: Double) -> Bool {
    if moves.values.contains(where: { now < $0.at + Self.moveMs / 1000 }) { return true }
    if karaokeActive(at: now) { return true }
    let nowDate = clock()
    if entries.contains(where: { TranscriptLayout.rowAlpha($0, now: nowDate) < 1 }) { return true }
    switch ink.effect {
    case .plain:
      return false
    case .morph:
      return tracks.values.contains { track in
        guard let last = track.starts.last else { return false }
        return last + ink.fadeMs / 1000 > now
      }
    case .typewriter:
      return tracks.values.contains { track in
        TranscriptInkMath.revealedCount(
          base: track.revealBase, elapsed: now - track.revealAt,
          charMs: ink.charMs, total: track.text.count
        ) < track.text.count
      }
    }
  }

  override func draw(_ dirtyRect: NSRect) {
    guard let ctx = NSGraphicsContext.current?.cgContext else { return }
    let ink = TranscriptInk.from(look)
    let now = CACurrentMediaTime()
    let nowDate = clock()
    let width = TranscriptLayout.width
    let extra = askedByRow.isEmpty ? 0 : TranscriptLayout.contextWidth + TranscriptLayout.contextGap
    let offsets = TranscriptLayout.rowOffsets(entries, width: width, contexts: askedByRow)
    var rects: [NSRect] = []
    for (i, entry) in entries.enumerated() {
      let key = TranscriptLayout.entryKey(entry)
      let height = TranscriptLayout.rowHeight(entry, width: width, context: askedByRow[key] ?? [])
      var offset = offsets[i]
      if let move = moves[key] {
        let p = TranscriptInkMath.progress(now: now, start: move.at, duration: Self.moveMs / 1000)
        offset = move.from + (offset - move.from) * CGFloat(p)
      }
      rects.append(NSRect(x: extra, y: bounds.height - offset - height, width: width, height: height))
    }
    for (i, entry) in entries.enumerated() {
      let key = TranscriptLayout.entryKey(entry)
      let row = rects[i]
      let height = row.height
      ctx.saveGState()
      ctx.setAlpha(TranscriptLayout.rowAlpha(entry, now: nowDate, relations: relations))

      let act = TranscriptFeed.willAct(entry)
      let live = entry.interim == true
      let accented = TranscriptLayout.accented(entry)
      let other = TranscriptLayout.otherSource(entry)
      let mic = TranscriptLayout.ownMic(entry)
      let textOnly = TranscriptLayout.textOnly(entry)
      let event = TranscriptFeed.isEvent(entry)
      let box = CGPath(roundedRect: row.insetBy(dx: 1, dy: 0), cornerWidth: 12, cornerHeight: 12, transform: nil)

      for fill in TranscriptLayout.rowFills(act: accented, other: other, mic: mic, textOnly: textOnly, event: event, look: look) {
        ctx.addPath(box)
        ctx.setFillColor(fill.cgColor)
        ctx.fillPath()
      }

      if textOnly && !accented {
        ctx.saveGState()
        ctx.addPath(box)
        ctx.setStrokeColor(look.inkDim.withAlphaComponent(0.6).cgColor)
        ctx.setLineWidth(1)
        ctx.setLineDash(phase: 0, lengths: [4, 3])
        ctx.strokePath()
        ctx.restoreGState()
      }

      let textX = row.minX + TranscriptLayout.padding + TranscriptLayout.barWidth + TranscriptLayout.barGap

      if accented {
        ctx.addPath(box)
        ctx.setStrokeColor(look.accent.withAlphaComponent(0.9).cgColor)
        ctx.setLineWidth(1.5)
        ctx.strokePath()
        let bar = NSRect(
          x: row.minX + TranscriptLayout.padding,
          y: row.minY + TranscriptLayout.padding,
          width: TranscriptLayout.barWidth,
          height: height - TranscriptLayout.padding * 2
        )
        ctx.setFillColor(look.accent.cgColor)
        ctx.fill(bar)
      }

      let speaker = TranscriptFeed.rowLabel(entry) as NSString
      let speakerAttrs: [NSAttributedString.Key: Any] = [
        .font: TranscriptLayout.speakerFont(),
        .foregroundColor: (accented || TranscriptFeed.isAgent(entry)) ? look.accent : (other ? look.ink : look.inkDim),
      ]
      let speakerPoint = NSPoint(x: textX, y: row.maxY - TranscriptLayout.padding - TranscriptLayout.speakerHeight + 1)
      speaker.draw(at: speakerPoint, withAttributes: speakerAttrs)
      let idText = "#\(TranscriptFeed.messageId(entry))" as NSString
      let idAttrs: [NSAttributedString.Key: Any] = [
        .font: TranscriptLayout.idFont(),
        .foregroundColor: look.inkDim.withAlphaComponent(0.6),
      ]
      let speakerWidth = speaker.size(withAttributes: speakerAttrs).width
      idText.draw(
        at: NSPoint(x: textX + speakerWidth + 6, y: speakerPoint.y + 1),
        withAttributes: idAttrs
      )
      let acknowledged = TranscriptFeed.acknowledged(entry)
      let tagRight = TranscriptLayout.tagRightEdge(row: row, acknowledged: acknowledged)
      let idWidth = idText.size(withAttributes: idAttrs).width
      var afterIdX = textX + speakerWidth + 6 + idWidth + 8
      if let lang = TranscriptFeed.languageTag(entry) {
        let label = lang as NSString
        let langAttrs: [NSAttributedString.Key: Any] = [
          .font: TranscriptLayout.idFont(),
          .foregroundColor: look.inkDim,
        ]
        let w = label.size(withAttributes: langAttrs).width
        let pill = NSRect(x: afterIdX - 3, y: speakerPoint.y - 2, width: w + 6, height: 15)
        if pill.maxX <= tagRight {
          ctx.saveGState()
          ctx.addPath(CGPath(roundedRect: pill, cornerWidth: 7.5, cornerHeight: 7.5, transform: nil))
          ctx.setFillColor(look.inkDim.withAlphaComponent(0.16).cgColor)
          ctx.fillPath()
          ctx.restoreGState()
          label.draw(at: NSPoint(x: afterIdX, y: speakerPoint.y + 1), withAttributes: langAttrs)
          afterIdX += w + 10
        }
      }
      if let rels = relationsByRow[key], !rels.isEmpty {
        for rel in rels {
          let label = "↪ #\(rel.to)" as NSString
          let relAttrs: [NSAttributedString.Key: Any] = [
            .font: TranscriptLayout.idFont(),
            .foregroundColor: look.accent,
          ]
          let w = label.size(withAttributes: relAttrs).width
          let pill = NSRect(x: afterIdX - 3, y: speakerPoint.y - 2, width: w + 6, height: 15)
          if pill.maxX <= tagRight {
            ctx.saveGState()
            ctx.addPath(CGPath(roundedRect: pill, cornerWidth: 7.5, cornerHeight: 7.5, transform: nil))
            ctx.setFillColor(look.accent.withAlphaComponent(0.20).cgColor)
            ctx.fillPath()
            ctx.restoreGState()
            label.draw(at: NSPoint(x: afterIdX, y: speakerPoint.y + 1), withAttributes: relAttrs)
            afterIdX += w + 10
          }
        }
      }
      if let reaction = reactionsByRow[key] {
        let emoji = reaction.emoji as NSString
        let emojiAttrs: [NSAttributedString.Key: Any] = [
          .font: NSFont.systemFont(ofSize: 12),
        ]
        let w = emoji.size(withAttributes: emojiAttrs).width
        let pill = NSRect(x: afterIdX - 3, y: speakerPoint.y - 2, width: w + 6, height: 15)
        if pill.maxX <= tagRight {
          ctx.saveGState()
          ctx.addPath(CGPath(roundedRect: pill, cornerWidth: 7.5, cornerHeight: 7.5, transform: nil))
          ctx.setFillColor(look.accent.withAlphaComponent(0.20).cgColor)
          ctx.fillPath()
          ctx.restoreGState()
          emoji.draw(at: NSPoint(x: afterIdX, y: speakerPoint.y), withAttributes: emojiAttrs)
          afterIdX += w + 10
        }
      }
      if let label = TranscriptFeed.turnLabel(entry, in: entries) {
        let turn = label as NSString
        let turnAttrs: [NSAttributedString.Key: Any] = [
          .font: TranscriptLayout.idFont(),
          .foregroundColor: look.accent.withAlphaComponent(0.85),
        ]
        let turnX = afterIdX
        let turnWidth = turn.size(withAttributes: turnAttrs).width
        if turnX + turnWidth <= tagRight {
          turn.draw(at: NSPoint(x: turnX, y: speakerPoint.y + 1), withAttributes: turnAttrs)
        }
      }
      if acknowledged && !event {
        let tag = "ACKNOWLEDGED" as NSString
        let tagAttrs: [NSAttributedString.Key: Any] = [
          .font: TranscriptLayout.speakerFont(),
          .foregroundColor: look.inkDim,
        ]
        let tagSize = tag.size(withAttributes: tagAttrs)
        tag.draw(
          at: NSPoint(x: tagRight - tagSize.width, y: row.maxY - TranscriptLayout.padding - TranscriptLayout.speakerHeight + 1),
          withAttributes: tagAttrs
        )
      } else if act && !event {
        let tag = "WILL ACT" as NSString
        let tagAttrs: [NSAttributedString.Key: Any] = [
          .font: TranscriptLayout.speakerFont(),
          .foregroundColor: look.accent,
        ]
        let tagSize = tag.size(withAttributes: tagAttrs)
        tag.draw(
          at: NSPoint(x: tagRight - tagSize.width, y: row.maxY - TranscriptLayout.padding - TranscriptLayout.speakerHeight + 1),
          withAttributes: tagAttrs
        )
      } else if event {
        let tag = "EVENT" as NSString
        let tagAttrs: [NSAttributedString.Key: Any] = [
          .font: TranscriptLayout.speakerFont(),
          .foregroundColor: look.inkDim,
        ]
        let tagSize = tag.size(withAttributes: tagAttrs)
        tag.draw(
          at: NSPoint(x: tagRight - tagSize.width, y: row.maxY - TranscriptLayout.padding - TranscriptLayout.speakerHeight + 1),
          withAttributes: tagAttrs
        )
      } else if live {
        let tag = "● LIVE" as NSString
        let tagAttrs: [NSAttributedString.Key: Any] = [
          .font: TranscriptLayout.speakerFont(),
          .foregroundColor: look.accent,
        ]
        let tagSize = tag.size(withAttributes: tagAttrs)
        tag.draw(
          at: NSPoint(x: tagRight - tagSize.width, y: row.maxY - TranscriptLayout.padding - TranscriptLayout.speakerHeight + 1),
          withAttributes: tagAttrs
        )
      } else if textOnly {
        let tag = "TEXT" as NSString
        let tagAttrs: [NSAttributedString.Key: Any] = [
          .font: TranscriptLayout.speakerFont(),
          .foregroundColor: look.inkDim,
        ]
        let tagSize = tag.size(withAttributes: tagAttrs)
        tag.draw(
          at: NSPoint(x: tagRight - tagSize.width, y: row.maxY - TranscriptLayout.padding - TranscriptLayout.speakerHeight + 1),
          withAttributes: tagAttrs
        )
      } else if TranscriptFeed.isEcho(entry) {
        let tag = "ECHO" as NSString
        let tagAttrs: [NSAttributedString.Key: Any] = [
          .font: TranscriptLayout.speakerFont(),
          .foregroundColor: look.inkDim,
        ]
        let tagSize = tag.size(withAttributes: tagAttrs)
        tag.draw(
          at: NSPoint(x: tagRight - tagSize.width, y: row.maxY - TranscriptLayout.padding - TranscriptLayout.speakerHeight + 1),
          withAttributes: tagAttrs
        )
      }

      let caption = TranscriptLayout.caption(entry)
      let rtl = TranscriptFeed.isRTL(entry)
      let captionW = TranscriptLayout.captionWidth(width: width)
      let captionH = TranscriptLayout.captionHeight(entry, width: width)
      let captionRect = NSRect(
        x: textX,
        y: row.minY + TranscriptLayout.padding,
        width: captionW,
        height: captionH
      )
      let track = tracks[key]
      if let timing = karaoke[key], timing.spans.count == TranscriptInkMath.words(caption).count {
        let karaokeWords = TranscriptLayout.layoutWords(caption, width: captionW)
        let captionTop = captionRect.maxY
        let elapsed = timing.elapsedMs()
        for (i, word) in karaokeWords.enumerated() {
          let state = KaraokeMath.litState(index: i, spans: timing.spans, elapsedMs: elapsed)
          let color: NSColor
          switch state {
          case 2: color = look.accent
          case 1: color = look.ink
          default: color = look.inkDim.withAlphaComponent(0.7)
          }
          let attrs: [NSAttributedString.Key: Any] = [
            .font: TranscriptLayout.captionFont(),
            .foregroundColor: color,
          ]
          let size = (word.text as NSString).size(withAttributes: attrs)
          let lineTop = captionTop - CGFloat(word.line) * TranscriptLayout.captionLineHeight
          let wordX = rtl ? captionW - word.x - size.width : word.x
          (word.text as NSString).draw(
            at: NSPoint(x: textX + wordX, y: lineTop - size.height),
            withAttributes: attrs
          )
        }
      } else if event {
        drawCaption(caption, in: captionRect, event: true)
      } else {
      switch ink.effect {
      case .plain:
        drawCaption(caption, in: captionRect, rtl: rtl)
      case .typewriter:
        if let track {
          let revealed = TranscriptInkMath.revealedCount(
            base: track.revealBase, elapsed: now - track.revealAt,
            charMs: ink.charMs, total: caption.count
          )
          drawCaption(String(caption.prefix(revealed)), in: captionRect, rtl: rtl)
        } else {
          drawCaption(caption, in: captionRect, rtl: rtl)
        }
      case .morph:
        if let track, track.tokens.count == TranscriptInkMath.words(caption).count {
          let words = TranscriptLayout.layoutWords(caption, width: captionW)
          let captionTop = captionRect.maxY
          for (i, word) in words.enumerated() {
            let start = i < track.starts.count ? track.starts[i] : -1
            let p = CGFloat(TranscriptInkMath.progress(now: now, start: start, duration: ink.fadeMs / 1000))
            if p <= 0 { continue }
            let attrs: [NSAttributedString.Key: Any] = [
              .font: TranscriptLayout.captionFont(),
              .foregroundColor: look.ink.withAlphaComponent(p),
            ]
            let size = (word.text as NSString).size(withAttributes: attrs)
            let lineTop = captionTop - CGFloat(word.line) * TranscriptLayout.captionLineHeight
            let rise = (1 - p) * 4
            let wordX = rtl ? captionW - word.x - size.width : word.x
            (word.text as NSString).draw(
              at: NSPoint(x: textX + wordX, y: lineTop - size.height - rise),
              withAttributes: attrs
            )
          }
        } else {
          drawCaption(caption, in: captionRect, rtl: rtl)
        }
      }
      }
      if let asked = askedByRow[key] {
        drawContextCard(asked, in: TranscriptLayout.contextCardRect(for: row))
      }
      ctx.restoreGState()
    }
    for (i, entry) in entries.enumerated() {
      let key = TranscriptLayout.entryKey(entry)
      guard let rels = relationsByRow[key], !rels.isEmpty else { continue }
      let fromRect = rects[i]
      for rel in rels {
        guard let j = entries.firstIndex(where: { TranscriptFeed.messageId($0) == rel.to }),
          j != i
        else { continue }
        let toRect = rects[j]
        let x = min(fromRect.minX, toRect.minX) + TranscriptLayout.padding - 3
        let y1 = toRect.midY
        let y2 = fromRect.midY
        let alpha = min(
          TranscriptLayout.rowAlpha(entry, now: nowDate, relations: relations),
          TranscriptLayout.rowAlpha(entries[j], now: nowDate, relations: relations))
        ctx.saveGState()
        ctx.setAlpha(alpha)
        ctx.setStrokeColor(look.accent.withAlphaComponent(0.9).cgColor)
        ctx.setFillColor(look.accent.cgColor)
        ctx.setLineWidth(2)
        ctx.setLineCap(.round)
        ctx.move(to: CGPoint(x: x, y: y1))
        ctx.addLine(to: CGPoint(x: x, y: y2))
        ctx.strokePath()
        for y in [y1, y2] {
          ctx.fillEllipse(in: CGRect(x: x - 2.5, y: y - 2.5, width: 5, height: 5))
        }
        ctx.restoreGState()
      }
    }
  }

  private func drawContextCard(_ asked: [TranscriptEntry], in card: NSRect) {
    guard let ctx = NSGraphicsContext.current?.cgContext else { return }
    let box = CGPath(roundedRect: card.insetBy(dx: 1, dy: 0), cornerWidth: 12, cornerHeight: 12, transform: nil)
    ctx.addPath(box)
    ctx.setFillColor(look.surface.cgColor)
    ctx.fillPath()
    ctx.addPath(box)
    ctx.setFillColor(look.inkDim.withAlphaComponent(0.10).cgColor)
    ctx.fillPath()
    ctx.addPath(box)
    ctx.setStrokeColor(look.inkDim.withAlphaComponent(0.45).cgColor)
    ctx.setLineWidth(1)
    ctx.strokePath()

    ctx.saveGState()
    ctx.clip(to: card.insetBy(dx: TranscriptLayout.contextPadding, dy: 0))

    let pad = TranscriptLayout.contextPadding
    let textW = TranscriptLayout.contextWidth - pad * 2
    var y = card.maxY - pad
    let tag = "ASKED" as NSString
    let tagAttrs: [NSAttributedString.Key: Any] = [
      .font: TranscriptLayout.speakerFont(),
      .foregroundColor: look.accent,
    ]
    let tagH = tag.size(withAttributes: tagAttrs).height
    y -= tagH
    tag.draw(at: NSPoint(x: pad, y: y), withAttributes: tagAttrs)
    y -= 4

    let idAttrs: [NSAttributedString.Key: Any] = [
      .font: TranscriptLayout.idFont(),
      .foregroundColor: look.inkDim.withAlphaComponent(0.7),
    ]
    let baseTextAttrs: [NSAttributedString.Key: Any] = [
      .font: TranscriptLayout.contextFont(),
      .foregroundColor: look.ink,
      .paragraphStyle: TranscriptLayout.captionStyle(),
    ]
    for m in asked {
      var textAttrs = baseTextAttrs
      if TranscriptFeed.isRTL(m) { textAttrs[.paragraphStyle] = TranscriptLayout.captionStyle(rtl: true) }
      let id = "#\(TranscriptFeed.messageId(m))" as NSString
      let idH = id.size(withAttributes: idAttrs).height
      let floorY = card.minY + pad
      guard y - idH > floorY else { break }
      y -= idH
      id.draw(at: NSPoint(x: pad, y: y), withAttributes: idAttrs)
      y -= 2
      let availH = y - floorY
      guard availH > 12 else { break }
      let text = TranscriptLayout.normalise(m.text) as NSString
      let need = text.boundingRect(
        with: NSSize(width: textW, height: .greatestFiniteMagnitude),
        options: [.usesLineFragmentOrigin], attributes: textAttrs
      ).height
      let drawH = min(ceil(need), availH)
      let drawRect = NSRect(x: pad, y: y - drawH, width: textW, height: drawH)
      text.draw(with: drawRect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: textAttrs)
      y = drawRect.minY - 4
      if need > availH { break }
    }
    ctx.restoreGState()
  }

  private func drawCaption(_ text: String, in rect: NSRect, event: Bool = false, rtl: Bool = false) {
    let attrs: [NSAttributedString.Key: Any] = [
      .font: event ? TranscriptLayout.eventFont() : TranscriptLayout.captionFont(),
      .foregroundColor: event ? look.inkDim : look.ink,
      .paragraphStyle: TranscriptLayout.captionStyle(rtl: rtl),
    ]
    (text as NSString).draw(
      with: rect,
      options: [.usesLineFragmentOrigin],
      attributes: attrs
    )
  }
}

enum ReplayButtonMode { case replay, pause, play }

final class ReplayButtonPanel {
  let panel: NSPanel
  private let view: ReplayButtonView

  init(onReplay: @escaping () -> Void) {
    let side = TranscriptLayout.replayHit
    let p = NSPanel(
      contentRect: NSRect(x: 0, y: 0, width: side, height: side),
      styleMask: [.borderless, .nonactivatingPanel],
      backing: .buffered,
      defer: false
    )
    p.isOpaque = false
    p.backgroundColor = .clear
    p.hasShadow = false
    p.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1)
    p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
    p.ignoresMouseEvents = false
    p.isMovableByWindowBackground = false

    let v = ReplayButtonView(frame: NSRect(x: 0, y: 0, width: side, height: side))
    v.onReplay = onReplay
    p.contentView = v
    self.panel = p
    self.view = v
  }

  func apply(look: SkinLook) {
    view.look = look
    view.needsDisplay = true
  }

  func setMode(_ mode: ReplayButtonMode, look: SkinLook? = nil) {
    view.mode = mode
    if let look { view.look = look }
    view.needsDisplay = true
  }

  func place(_ frame: NSRect, look: SkinLook, alpha: CGFloat = 1) {
    panel.setFrame(frame, display: true)
    panel.alphaValue = max(0, min(1, alpha))
    view.look = look
    view.needsDisplay = true
    panel.orderFrontRegardless()
  }

  func hide() { panel.orderOut(nil) }
  var isVisible: Bool { panel.isVisible }
  var frame: NSRect { panel.frame }
}

final class ReplayButtonView: NSView {
  var onReplay: (() -> Void)?
  var look = SkinLook(skin: nil)
  var mode: ReplayButtonMode = .replay

  override func draw(_ dirtyRect: NSRect) {
    guard let ctx = NSGraphicsContext.current?.cgContext else { return }
    let side = TranscriptLayout.replaySize
    let glyph = NSRect(
      x: (bounds.width - side) / 2,
      y: (bounds.height - side) / 2,
      width: side,
      height: side
    )
    switch mode {
    case .replay:
      TranscriptLayout.drawReplayGlyph(in: ctx, rect: glyph, color: look.inkDim)
    case .pause:
      TranscriptLayout.drawPauseGlyph(in: ctx, rect: glyph, color: look.ink)
    case .play:
      TranscriptLayout.drawPlayGlyph(in: ctx, rect: glyph, color: look.ink)
    }
  }

  override func mouseDown(with event: NSEvent) {
    onReplay?()
  }

  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

  override func hitTest(_ point: NSPoint) -> NSView? {
    bounds.contains(point) ? self : nil
  }
}

enum MarkButtonKind {
  case acknowledge
  case clear
}

final class MarkButtonPanel {
  let panel: NSPanel
  private let view: MarkButtonView

  init(kind: MarkButtonKind, onTap: @escaping () -> Void) {
    let side = TranscriptLayout.ackHit
    let p = NSPanel(
      contentRect: NSRect(x: 0, y: 0, width: side, height: side),
      styleMask: [.borderless, .nonactivatingPanel],
      backing: .buffered,
      defer: false
    )
    p.isOpaque = false
    p.backgroundColor = .clear
    p.hasShadow = false
    p.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1)
    p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
    p.ignoresMouseEvents = false
    p.isMovableByWindowBackground = false

    let v = MarkButtonView(frame: NSRect(x: 0, y: 0, width: side, height: side), kind: kind)
    v.onTap = onTap
    p.contentView = v
    self.panel = p
    self.view = v
  }

  func setAcknowledged(_ on: Bool) {
    view.acknowledged = on
    view.needsDisplay = true
  }

  func apply(look: SkinLook) {
    view.look = look
    view.needsDisplay = true
  }

  func place(_ frame: NSRect, look: SkinLook, alpha: CGFloat = 1) {
    panel.setFrame(frame, display: true)
    panel.alphaValue = max(0, min(1, alpha))
    view.look = look
    view.needsDisplay = true
    panel.orderFrontRegardless()
  }

  func hide() { panel.orderOut(nil) }
  var isVisible: Bool { panel.isVisible }
  var frame: NSRect { panel.frame }
}

final class MarkButtonView: NSView {
  var onTap: (() -> Void)?
  var look = SkinLook(skin: nil)
  let kind: MarkButtonKind
  var acknowledged = false

  init(frame: NSRect, kind: MarkButtonKind) {
    self.kind = kind
    super.init(frame: frame)
  }

  required init?(coder: NSCoder) { nil }

  override func draw(_ dirtyRect: NSRect) {
    guard let ctx = NSGraphicsContext.current?.cgContext else { return }
    let side = TranscriptLayout.ackSize
    let glyph = NSRect(
      x: (bounds.width - side) / 2,
      y: (bounds.height - side) / 2,
      width: side,
      height: side
    )
    switch kind {
    case .acknowledge:
      TranscriptLayout.drawAckGlyph(
        in: ctx, rect: glyph, color: acknowledged ? look.accent : look.inkDim)
    case .clear:
      TranscriptLayout.drawClearGlyph(in: ctx, rect: glyph, color: look.ink)
    }
  }

  override func mouseDown(with event: NSEvent) {
    onTap?()
  }

  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

  override func hitTest(_ point: NSPoint) -> NSView? {
    bounds.contains(point) ? self : nil
  }
}
