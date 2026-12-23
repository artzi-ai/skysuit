import AppKit
import Foundation

/// THE SPARK HOVER FLOATY: hovering the SPARK graph of the timings
/// window opens a floaty beside the window with the SAME two series (burn + tokens)
/// over the four windows — DAILY, HOURLY, MINUTE, SECOND — ONE GRAPH ON TOP OF THE
/// OTHER, top to bottom in his order.
///
/// Pure geometry first (`TimingsSparkHoverModel` / `TimingsSparkHoverLayout`) so the
/// stack, the labels and the block rects are testable without a window; the view and
/// the panel below are only the drawing and the window.

/// One window's graph in the hover floaty.
struct TimingsSparkHoverEntry: Equatable {
  let window: TimingsSparkWindow
  /// `DAILY · last 14 d` — the window's own name and its bucket count
  let title: String
  /// `burn $/d` · `tokens/d` — the two series' legends for this window's unit
  let burnLabel: String
  let tokenLabel: String
  /// the window's series as the feed STATES them (no hour fallback); nil = the
  /// feed carries no reading in this window
  let data: TimingsSparkData?
}

enum TimingsSparkHoverModel {
  /// the stack, top to bottom — his order: daily, hourly, minute, second
  static let order: [TimingsSparkWindow] = [.day, .hour, .minute, .second]

  static func entries(_ feed: TimingsFeed?) -> [TimingsSparkHoverEntry] {
    order.map { w in
      let d = TimingsText.sparkWindowData(feed, window: w)
      // the writer's own bucket count when it states one, else the array length, else the nominal
      let buckets = feed?.sparkline?.windows?[w]?.buckets ?? d?.buckets ?? w.nominalBuckets
      return TimingsSparkHoverEntry(
        window: w,
        title: "\(w.displayName) · last \(buckets) \(w.unit)",
        burnLabel: "burn $/\(w.unit)",
        tokenLabel: "tokens/\(w.unit)",
        data: d)
    }
  }
}

enum TimingsSparkHoverLayout {
  static let width: CGFloat = 360
  static let padX: CGFloat = 14
  static let padTop: CGFloat = 11
  static let padBottom: CGFloat = 11
  static let corner: CGFloat = 12
  static let blockGap: CGFloat = 10
  /// the window's title + legends line
  static let headHeight: CGFloat = 12
  static let plotHeight: CGFloat = 34
  /// `no reading in this window` line when the feed has no data for the window
  static let emptyHeight: CGFloat = 12

  /// One placed graph, in the floaty's own (bottom-left) coordinates.
  struct Block: Equatable {
    let entry: TimingsSparkHoverEntry
    let head: NSRect
    /// the plot for a window with data (nil when the window has no reading)
    let plot: NSRect?
    /// the `no reading` line rect (nil when the window has data)
    let note: NSRect?
  }

  static func blockHeight(_ e: TimingsSparkHoverEntry) -> CGFloat {
    headHeight + (e.data == nil ? emptyHeight : plotHeight)
  }

  static func size(_ entries: [TimingsSparkHoverEntry]) -> NSSize {
    var h = padTop + padBottom
    for (i, e) in entries.enumerated() {
      h += blockHeight(e)
      if i > 0 { h += blockGap }
    }
    return NSSize(width: width, height: ceil(h))
  }

  static func place(_ entries: [TimingsSparkHoverEntry], in size: NSSize) -> [Block] {
    var out: [Block] = []
    let innerX = padX
    let innerW = size.width - padX * 2
    var y = size.height - padTop
    for (i, e) in entries.enumerated() {
      if i > 0 { y -= blockGap }
      let head = NSRect(x: innerX, y: y - headHeight, width: innerW, height: headHeight)
      y -= headHeight
      if e.data != nil {
        let plot = NSRect(x: innerX, y: y - plotHeight, width: innerW, height: plotHeight)
        y -= plotHeight
        out.append(Block(entry: e, head: head, plot: plot, note: nil))
      } else {
        let note = NSRect(x: innerX, y: y - emptyHeight, width: innerW, height: emptyHeight)
        y -= emptyHeight
        out.append(Block(entry: e, head: head, plot: nil, note: note))
      }
    }
    return out
  }
}

final class TimingsSparkHoverView: NSView {
  var entries: [TimingsSparkHoverEntry] = [] { didSet { needsDisplay = true } }
  var look = SkinLook(skin: nil)

  override var isOpaque: Bool { false }

  override func draw(_ dirtyRect: NSRect) {
    guard !entries.isEmpty else { return }
    let card = NSBezierPath(
      roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: TimingsSparkHoverLayout.corner,
      yRadius: TimingsSparkHoverLayout.corner)
    look.surface.setFill()
    card.fill()
    look.accentSoft.setStroke()
    card.lineWidth = 1
    card.stroke()

    let ctx = NSGraphicsContext.current?.cgContext
    let headFont = SkysuitFont.monospaced(10, weight: .semibold)
    let legendFont = SkysuitFont.monospaced(9, weight: .regular)
    let noteFont = SkysuitFont.monospaced(9, weight: .regular)

    for block in TimingsSparkHoverLayout.place(entries, in: bounds.size) {
      let e = block.entry
      // the window's title, left of the head line
      (e.title as NSString).draw(
        at: NSPoint(x: block.head.minX, y: block.head.minY),
        withAttributes: [.font: headFont, .foregroundColor: look.accent])
      // the two series' legends for this window's unit, right of the head line
      let tokenText = e.tokenLabel as NSString
      let tokenAttrs: [NSAttributedString.Key: Any] = [
        .font: legendFont, .foregroundColor: look.sparkTokens,
      ]
      let tw = tokenText.size(withAttributes: tokenAttrs).width
      tokenText.draw(
        at: NSPoint(x: block.head.maxX - tw, y: block.head.minY + 1),
        withAttributes: tokenAttrs)
      let burnText = e.burnLabel as NSString
      let bw = burnText.size(withAttributes: [.font: legendFont]).width
      burnText.draw(
        at: NSPoint(x: block.head.maxX - tw - 10 - bw, y: block.head.minY + 1),
        withAttributes: [.font: legendFont, .foregroundColor: look.accent])

      if let plot = block.plot, let data = e.data, let ctx {
        drawPlot(ctx, data, in: plot)
      } else if let note = block.note {
        ("no reading in this window" as NSString).draw(
          at: NSPoint(x: note.minX, y: note.minY + 1),
          withAttributes: [.font: noteFont, .foregroundColor: look.inkDim])
      }
    }
  }

  /// The two series over ONE window's plane — the same normalise + gap rule the
  /// panel's own SPARK graph uses (`TimingsSparkPlane`).
  private func drawPlot(_ ctx: CGContext, _ data: TimingsSparkData, in plot: NSRect) {
    ctx.setStrokeColor(look.accentSoft.cgColor)
    ctx.setLineWidth(1)
    ctx.move(to: NSPoint(x: plot.minX, y: plot.minY))
    ctx.addLine(to: NSPoint(x: plot.maxX, y: plot.minY))
    ctx.strokePath()
    let series: [(values: [Double?], color: NSColor)] = [
      (data.burnUsdPerHour, look.accent),
      (data.tokensPerHour, look.sparkTokens),
    ]
    for s in series {
      for seg in TimingsSparkPlane.segments(s.values, in: plot) {
        if seg.count == 1 {
          ctx.setFillColor(s.color.cgColor)
          ctx.fillEllipse(in: NSRect(x: seg[0].x - 1.5, y: seg[0].y - 1.5, width: 3, height: 3))
        } else {
          ctx.setStrokeColor(s.color.cgColor)
          ctx.setLineWidth(1.5)
          ctx.move(to: seg[0])
          for p in seg.dropFirst() { ctx.addLine(to: p) }
          ctx.strokePath()
        }
      }
    }
  }
}

/// The spark hover floaty's window: borderless, never key, click-through (the
/// mouse stays on the timings window — the floaty only tells), hung just right of
/// the timings window like the item detail floaty.
final class TimingsSparkHoverPanel {
  private let panel: NSPanel
  private let view: TimingsSparkHoverView

  init() {
    let size = NSSize(width: TimingsSparkHoverLayout.width, height: 240)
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

    let view = TimingsSparkHoverView(frame: NSRect(origin: .zero, size: size))
    view.autoresizingMask = [.width, .height]
    panel.contentView = view
    self.panel = panel
    self.view = view
  }

  var isVisible: Bool { panel.isVisible }
  var frame: NSRect { panel.frame }

  /// Show the four stacked graphs beside the timings window (`cardFrame`, screen
  /// coords), the floaty's top aligned with the SPARK graph (`sparkScreen`).
  func show(
    entries: [TimingsSparkHoverEntry], sparkScreen: NSRect, cardFrame: NSRect, screen: NSRect,
    look: SkinLook? = nil
  ) {
    if let look { view.look = look }
    let size = TimingsSparkHoverLayout.size(entries)
    let frame = TimingsDetailLayout.placement(
      cardFrame: cardFrame, rowScreen: sparkScreen, size: size, screen: screen)
    view.entries = entries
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
