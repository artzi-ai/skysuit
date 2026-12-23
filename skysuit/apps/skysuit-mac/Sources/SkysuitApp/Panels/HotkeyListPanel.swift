import AppKit
import Carbon.HIToolbox

struct HotkeyListRow: Equatable {
  let action: String?
  let chord: String
  let label: String
}

enum HotkeyListContent {
  static func rows(bindings: [String: HotkeyBinding] = HotkeyBindings.defaults()) -> [HotkeyListRow] {
    let defaults = HotkeyBindings.defaults()
    var out: [HotkeyListRow] = HotkeyAction.all.map { action in
      let b = bindings[action] ?? defaults[action]!
      return HotkeyListRow(action: action, chord: b.label, label: HotkeyAction.title(action))
    }
    out.append(HotkeyListRow(action: nil, chord: "esc esc", label: "STOP the agent"))
    return out
  }

  static var rows: [HotkeyListRow] { rows() }

  static let hint = "hold ⇧ shift to keep this open · click a shortcut to change it"
  static let pinnedHint = "click ✕ to close · click a shortcut to change it"
  static let recordingHint = "press the new shortcut · esc cancels"
}

struct HotkeyListHoverState: Equatable {
  private(set) var latched = false
  private var shiftDuringVisit = false
  private var wasHovering = false

  mutating func tick(hovering: Bool, shiftHeld: Bool, recording: Bool = false, wasShown: Bool) -> Bool {
    if hovering {
      if shiftHeld { shiftDuringVisit = true }
      wasHovering = true
      return true
    }
    if wasHovering {
      latched = shiftHeld || shiftDuringVisit
      shiftDuringVisit = false
      wasHovering = false
    } else if shiftHeld && wasShown {
      latched = true
    }
    return recording || latched
  }

  mutating func close() {
    latched = false
    shiftDuringVisit = false
    wasHovering = false
  }
}

enum HotkeyListHover {
  static func shiftHeld() -> Bool {
    CGEventSource.flagsState(.combinedSessionState).contains(.maskShift)
  }
}

enum HotkeyListLayout {
  static let chordFontSize: CGFloat = 18
  static let labelFontSize: CGFloat = 15
  static let hintFontSize: CGFloat = 12
  static let paddingX: CGFloat = 20
  static let paddingY: CGFloat = 14
  static let corner: CGFloat = 14
  static let rowGap: CGFloat = 8
  static let columnGap: CGFloat = 18
  static let hintGap: CGFloat = 10
  static let bottomInset: CGFloat = 28
  static let keycapPadX: CGFloat = 8
  static let closeSize: CGFloat = 20
  static let closeGap: CGFloat = 8

  static func chordFont() -> NSFont { SkysuitFont.monospaced(chordFontSize, weight: .semibold) }
  static func labelFont() -> NSFont { SkysuitFont.monospaced(labelFontSize, weight: .regular) }
  static func hintFont() -> NSFont { SkysuitFont.monospaced(hintFontSize, weight: .regular) }
  static let chordKern: CGFloat = 1.5

  static func chordTextWidth(_ text: String) -> CGFloat {
    ceil((text as NSString).size(withAttributes: [.font: chordFont(), .kern: chordKern]).width)
  }

  static func chordWidth(_ text: String) -> CGFloat {
    chordTextWidth(text) + keycapPadX * 2
  }

  static func lineHeight() -> CGFloat {
    let f = chordFont()
    return ceil(f.ascender - f.descender + f.leading)
  }

  static func hintLineHeight() -> CGFloat {
    let f = hintFont()
    return ceil(f.ascender - f.descender + f.leading)
  }

  static func textWidth(_ text: String, font: NSFont) -> CGFloat {
    ceil((text as NSString).size(withAttributes: [.font: font]).width)
  }

  static func chordColumnWidth(rows: [HotkeyListRow]) -> CGFloat {
    rows.map { chordWidth($0.chord) }.max() ?? 0
  }

  static func labelColumnWidth(rows: [HotkeyListRow]) -> CGFloat {
    rows.map { textWidth($0.label, font: labelFont()) }.max() ?? 0
  }

  static func size(rows: [HotkeyListRow] = HotkeyListContent.rows) -> NSSize {
    let chordCol = chordColumnWidth(rows: rows)
    let labelCol = labelColumnWidth(rows: rows)
    let n = CGFloat(rows.count)
    let rowsHeight = n * lineHeight() + max(0, n - 1) * rowGap
    let height = paddingY * 2 + rowsHeight + hintGap + hintLineHeight()
    let content = paddingX * 2 + chordCol + columnGap + labelCol
    let hint = paddingX * 2 + textWidth(HotkeyListContent.hint, font: hintFont()) + closeSize + closeGap
    return NSSize(width: ceil(max(content, hint)), height: ceil(height))
  }

  static func origin(size: NSSize, visibleFrame vis: NSRect) -> NSPoint {
    NSPoint(x: vis.midX - size.width / 2, y: vis.minY + bottomInset)
  }

  static func origin(size: NSSize, screen: NSScreen) -> NSPoint {
    origin(size: size, visibleFrame: screen.visibleFrame)
  }

  static func rowRect(_ index: Int, in bounds: NSRect) -> NSRect {
    let lh = lineHeight()
    let top = bounds.maxY - paddingY - CGFloat(index) * (lh + rowGap)
    return NSRect(x: paddingX, y: top - lh, width: bounds.width - paddingX * 2, height: lh)
  }

  static func chordRect(_ index: Int, in bounds: NSRect, rows: [HotkeyListRow] = HotkeyListContent.rows) -> NSRect {
    let row = rowRect(index, in: bounds)
    return NSRect(x: row.minX, y: row.minY, width: chordColumnWidth(rows: rows), height: row.height)
  }

  static func labelRect(_ index: Int, in bounds: NSRect, rows: [HotkeyListRow] = HotkeyListContent.rows) -> NSRect {
    let row = rowRect(index, in: bounds)
    let x = row.minX + chordColumnWidth(rows: rows) + columnGap
    return NSRect(x: x, y: row.minY, width: max(0, row.maxX - x), height: row.height)
  }

  static func hintRect(in bounds: NSRect) -> NSRect {
    let h = hintLineHeight()
    return NSRect(
      x: paddingX, y: paddingY, width: bounds.width - paddingX * 2 - closeSize - closeGap, height: h)
  }

  static func closeRect(in bounds: NSRect) -> NSRect {
    let cy = paddingY + hintLineHeight() / 2
    return NSRect(
      x: bounds.maxX - paddingX - closeSize, y: cy - closeSize / 2,
      width: closeSize, height: closeSize)
  }

  static func rowIndex(at point: NSPoint, in bounds: NSRect, rowCount: Int) -> Int? {
    for i in 0..<rowCount {
      if rowRect(i, in: bounds).contains(point) { return i }
    }
    return nil
  }

  static func editableAction(at point: NSPoint, in bounds: NSRect, rows: [HotkeyListRow]) -> String? {
    guard let i = rowIndex(at: point, in: bounds, rowCount: rows.count) else { return nil }
    return rows[i].action
  }
}

enum AvatarHover {
  static func contains(
    point: NSPoint, lensFrame: NSRect, agentFrame: NSRect? = nil, faceHit: Bool? = nil
  ) -> Bool {
    if let agentFrame, agentFrame.contains(point) { return true }
    if let faceHit { return faceHit }
    let c = NSPoint(x: lensFrame.midX, y: lensFrame.midY)
    let r = min(lensFrame.width, lensFrame.height) / 2
    return hypot(point.x - c.x, point.y - c.y) <= r
  }
}

final class HotkeyListView: NSView {
  var look = SkinLook(skin: nil)
  var rows: [HotkeyListRow] = HotkeyListContent.rows
  var recordingAction: String?
  var notice: String?
  var noticeUntil = Date.distantPast
  var interactive = false
  var onRowClick: ((String) -> Void)?
  var onKeyDown: ((UInt32, UInt32) -> Void)?
  var onCancel: (() -> Void)?
  var onClose: (() -> Void)?

  override var acceptsFirstResponder: Bool { interactive }
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

  var hintText: String {
    if let notice { return notice }
    if recordingAction != nil { return HotkeyListContent.recordingHint }
    return interactive ? HotkeyListContent.pinnedHint : HotkeyListContent.hint
  }

  override func draw(_ dirtyRect: NSRect) {
    guard let ctx = NSGraphicsContext.current?.cgContext else { return }
    let path = CGPath(
      roundedRect: bounds, cornerWidth: HotkeyListLayout.corner, cornerHeight: HotkeyListLayout.corner,
      transform: nil)
    ctx.setFillColor(look.surface.cgColor)
    ctx.addPath(path)
    ctx.fillPath()
    ctx.setStrokeColor(look.accentSoft.cgColor)
    ctx.setLineWidth(1)
    ctx.addPath(path)
    ctx.strokePath()

    let chordPara = NSMutableParagraphStyle()
    chordPara.alignment = .center
    chordPara.lineBreakMode = .byClipping
    let chordAttrs: [NSAttributedString.Key: Any] = [
      .font: HotkeyListLayout.chordFont(),
      .foregroundColor: look.accent,
      .paragraphStyle: chordPara,
      .kern: HotkeyListLayout.chordKern,
    ]
    let labelPara = NSMutableParagraphStyle()
    labelPara.alignment = .left
    labelPara.lineBreakMode = .byClipping
    let labelAttrs: [NSAttributedString.Key: Any] = [
      .font: HotkeyListLayout.labelFont(),
      .foregroundColor: look.ink,
      .paragraphStyle: labelPara,
    ]

    for (i, row) in rows.enumerated() {
      let chordRect = HotkeyListLayout.chordRect(i, in: bounds, rows: rows)
      let isRecording = recordingAction != nil && recordingAction == row.action
      let pill = chordRect.insetBy(dx: 0, dy: -1)
      let pillPath = CGPath(
        roundedRect: pill, cornerWidth: 7, cornerHeight: 7, transform: nil)
      ctx.setFillColor(
        (isRecording ? look.accent : look.accentSoft).cgColor)
      ctx.addPath(pillPath)
      ctx.fillPath()
      ctx.setStrokeColor(look.accent.cgColor)
      ctx.setLineWidth(isRecording ? 2 : 1)
      ctx.addPath(pillPath)
      ctx.strokePath()

      let chordText = isRecording ? "…" : row.chord
      (chordText as NSString).draw(in: chordRect, withAttributes: chordAttrs)
      (row.label as NSString).draw(
        in: HotkeyListLayout.labelRect(i, in: bounds, rows: rows), withAttributes: labelAttrs)
    }

    let hintPara = NSMutableParagraphStyle()
    hintPara.alignment = .center
    hintPara.lineBreakMode = .byClipping
    let hintAttrs: [NSAttributedString.Key: Any] = [
      .font: HotkeyListLayout.hintFont(),
      .foregroundColor: notice != nil ? look.accent : look.inkDim,
      .paragraphStyle: hintPara,
    ]
    (hintText as NSString).draw(
      in: HotkeyListLayout.hintRect(in: bounds), withAttributes: hintAttrs)

    if interactive {
      let box = HotkeyListLayout.closeRect(in: bounds)
      let circle = CGPath(ellipseIn: box.insetBy(dx: 1, dy: 1), transform: nil)
      ctx.setFillColor(look.accentSoft.cgColor)
      ctx.addPath(circle)
      ctx.fillPath()
      ctx.setStrokeColor(look.accent.cgColor)
      ctx.setLineWidth(1)
      ctx.addPath(circle)
      ctx.strokePath()
      let closeAttrs: [NSAttributedString.Key: Any] = [
        .font: SkysuitFont.monospaced(12, weight: .bold),
        .foregroundColor: look.ink,
      ]
      let glyph = "✕" as NSString
      let gs = glyph.size(withAttributes: closeAttrs)
      glyph.draw(
        at: NSPoint(x: box.midX - gs.width / 2, y: box.midY - gs.height / 2),
        withAttributes: closeAttrs)
    }
  }

  override func hitTest(_ point: NSPoint) -> NSView? {
    interactive ? self : nil
  }

  override func mouseDown(with event: NSEvent) {
    guard interactive else { return }
    let p = convert(event.locationInWindow, from: nil)
    if HotkeyListLayout.closeRect(in: bounds).contains(p) {
      onClose?()
      return
    }
    if let action = HotkeyListLayout.editableAction(at: p, in: bounds, rows: rows) {
      onRowClick?(action)
    }
  }

  override func keyDown(with event: NSEvent) {
    guard recordingAction != nil else {
      super.keyDown(with: event)
      return
    }
    let mods = HotkeyChordParser.carbonModifiers(event.modifierFlags)
    let code = UInt32(event.keyCode)
    if code == UInt32(kVK_Escape) && mods == 0 {
      onCancel?()
      return
    }
    onKeyDown?(code, mods)
  }
}

final class HotkeyListWindow: NSPanel {
  override var canBecomeKey: Bool { true }
}

final class HotkeyListPanel {
  private let panel: HotkeyListWindow
  private let view: HotkeyListView
  private(set) var rows: [HotkeyListRow]

  var onPickAction: ((String) -> Void)?
  var onNewChord: ((String, UInt32, UInt32) -> Void)?
  var onCancelRecording: (() -> Void)?
  var onClose: (() -> Void)?

  init(rows: [HotkeyListRow] = HotkeyListContent.rows) {
    self.rows = rows
    let screen = NSScreen.main ?? NSScreen.screens[0]
    let size = HotkeyListLayout.size(rows: rows)
    let panel = HotkeyListWindow(
      contentRect: NSRect(origin: HotkeyListLayout.origin(size: size, screen: screen), size: size),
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
    panel.hidesOnDeactivate = false

    let view = HotkeyListView(frame: NSRect(origin: .zero, size: size))
    view.rows = rows
    panel.contentView = view
    self.panel = panel
    self.view = view

    view.onRowClick = { [weak self] action in
      self?.onPickAction?(action)
    }
    view.onKeyDown = { [weak self] keyCode, mods in
      guard let self, let action = self.view.recordingAction else { return }
      self.onNewChord?(action, keyCode, mods)
    }
    view.onCancel = { [weak self] in
      self?.onCancelRecording?()
    }
    view.onClose = { [weak self] in
      self?.onClose?()
    }
  }

  var isVisible: Bool { panel.isVisible }
  var isRecording: Bool { view.recordingAction != nil }
  var isHoldingNotice: Bool { view.recordingAction == nil && view.noticeUntil > Date() }
  var frame: NSRect { panel.frame }
  var currentRows: [HotkeyListRow] { rows }

  func show() { panel.orderFrontRegardless() }
  func hide() {
    panel.orderOut(nil)
    view.notice = nil
    view.noticeUntil = Date.distantPast
  }

  func setInteractive(_ on: Bool) {
    if view.interactive != on {
      view.interactive = on
      view.needsDisplay = true
    }
    panel.ignoresMouseEvents = !on
  }

  func setRows(_ newRows: [HotkeyListRow], screen: NSScreen = NSScreen.main ?? NSScreen.screens[0]) {
    rows = newRows
    view.rows = newRows
    let size = HotkeyListLayout.size(rows: newRows)
    view.frame = NSRect(origin: .zero, size: size)
    panel.setFrame(
      NSRect(origin: HotkeyListLayout.origin(size: size, screen: screen), size: size), display: true)
    view.needsDisplay = true
  }

  func place(screen: NSScreen) {
    let size = HotkeyListLayout.size(rows: rows)
    panel.setFrame(NSRect(origin: HotkeyListLayout.origin(size: size, screen: screen), size: size), display: true)
  }

  func beginRecording(action: String) {
    view.recordingAction = action
    view.notice = nil
    view.noticeUntil = Date.distantPast
    setInteractive(true)
    panel.makeKeyAndOrderFront(nil)
    panel.makeFirstResponder(view)
    NSApp.activate(ignoringOtherApps: true)
    view.needsDisplay = true
  }

  func endRecording(notice: String? = nil) {
    view.recordingAction = nil
    view.notice = notice
    view.noticeUntil = notice == nil ? Date.distantPast : Date().addingTimeInterval(2.5)
    if panel.isKeyWindow {
      panel.resignKey()
      NSApp.deactivate()
    }
    view.needsDisplay = true
  }

  func showNotice(_ text: String) {
    view.notice = text
    view.noticeUntil = Date().addingTimeInterval(2.5)
    view.needsDisplay = true
  }

  func apply(look: SkinLook) {
    view.look = look
    view.needsDisplay = true
  }
}
