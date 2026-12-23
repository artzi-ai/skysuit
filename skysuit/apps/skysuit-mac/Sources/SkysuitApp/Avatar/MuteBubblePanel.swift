import AppKit

final class MuteBubblePanel {
  static func notchWidth(for screen: NSScreen?) -> CGFloat? {
    guard let screen,
      let left = screen.auxiliaryTopLeftArea,
      let right = screen.auxiliaryTopRightArea
    else { return nil }
    let w = screen.frame.width - left.width - right.width
    return w > 40 ? w : nil
  }

  static func lensDiameter(notchWidth: CGFloat?) -> CGFloat {
    ((notchWidth ?? 176) * 0.5).rounded()
  }

  static func lensDiameter(for screen: NSScreen?) -> CGFloat {
    lensDiameter(notchWidth: notchWidth(for: screen))
  }

  static func slotWidth(slot: SkinSlot?, notchWidth: CGFloat?) -> CGFloat {
    let span = slot?.span.flatMap { $0.isFinite && $0 > 0 ? CGFloat($0) : nil } ?? 1
    switch slot?.width {
    case .points(let p) where p.isFinite && p > 0:
      return (p * span).rounded()
    case .notch:
      if let n = notchWidth { return (n * span).rounded() }
    default:
      break
    }
    return lensDiameter(notchWidth: notchWidth)
  }

  static func slotHeight(for look: SkinLook, screen: NSScreen?) -> CGFloat {
    let w = slotWidth(for: look, screen: screen)
    if let face = look.face, let aspect = SkinGlyph.faceAspect(face.image), aspect > 0 {
      return (w / aspect).rounded()
    }
    return w
  }

  static func slotWidth(for look: SkinLook, screen: NSScreen?) -> CGFloat {
    slotWidth(slot: look.slot, notchWidth: notchWidth(for: screen))
  }

  static func declaresSlot(_ slot: SkinSlot?) -> Bool {
    if let width = slot?.width {
      switch width {
      case .points(let p): return p.isFinite && p > 0
      case .notch: return true
      }
    }
    return false
  }

  static func notchBottom(for screen: NSScreen) -> CGFloat {
    let inset = screen.safeAreaInsets.top
    return inset > 0 ? screen.frame.maxY - inset : screen.visibleFrame.maxY
  }

  private(set) static var activeSlotWidth: CGFloat?
  private(set) static var activeSlotHeight: CGFloat?
  private(set) static var activeHangsFromNotch = false

  static func currentSlotWidth(for screen: NSScreen? = nil) -> CGFloat {
    let s = screen ?? NSScreen.main ?? NSScreen.screens.first
    return activeSlotWidth ?? lensDiameter(for: s)
  }

  static func liveTopInset(for screen: NSScreen) -> CGFloat {
    guard let width = activeSlotWidth else { return lensTopInset(for: screen) }
    let h = activeSlotHeight ?? width
    let origin = origin(for: screen, slotWidth: width, slotHeight: h, hangsFromNotch: activeHangsFromNotch)
    let top = origin.y + size(for: screen, slotWidth: width, slotHeight: h).height - lensPadding
    return max(0, screen.visibleFrame.maxY - top)
  }

  static let lensPadding: CGFloat = 50

  static func size(for screen: NSScreen?) -> NSSize {
    size(for: screen, slotWidth: lensDiameter(for: screen))
  }

  static func size(for screen: NSScreen?, slotWidth: CGFloat, slotHeight: CGFloat? = nil) -> NSSize {
    let h = (slotHeight ?? slotWidth).rounded()
    return NSSize(width: slotWidth.rounded() + 2 * lensPadding, height: h + 2 * lensPadding)
  }

  static var size: NSSize { size(for: NSScreen.main ?? NSScreen.screens.first) }

  static func origin(for screen: NSScreen, slotWidth: CGFloat, slotHeight: CGFloat? = nil, hangsFromNotch: Bool) -> NSPoint {
    let size = size(for: screen, slotWidth: slotWidth, slotHeight: slotHeight)
    let vis = screen.visibleFrame
    if hangsFromNotch {
      let top = notchBottom(for: screen)
      let h = (slotHeight ?? slotWidth).rounded()
      return NSPoint(x: screen.frame.midX - size.width / 2, y: top - h - lensPadding)
    }
    let lensY = vis.maxY - slotWidth
    var y = lensY - lensPadding
    if y + size.height > screen.frame.maxY { y = screen.frame.maxY - size.height }
    return NSPoint(x: vis.midX - size.width / 2, y: y)
  }

  static func origin(for screen: NSScreen) -> NSPoint {
    origin(for: screen, slotWidth: lensDiameter(for: screen), hangsFromNotch: false)
  }

  /// How far (pt) a dragged origin may be from a hotspot and still snap in.
  static let magnetRadius: CGFloat = 28
  /// How far (pt) the panel may be from the notched home and still count as
  /// attached to its notch.
  static let attachSlop: CGFloat = 6

  /// The avatar's magnetic HOTSPOT origins for a slot: the
  /// skin's own home — centred under the notch for a notch slot, the top-centre
  /// lens otherwise.
  static func hotspotOrigins(
    for screen: NSScreen, slotWidth: CGFloat, slotHeight: CGFloat, hangsFromNotch: Bool
  ) -> [NSPoint] {
    [origin(for: screen, slotWidth: slotWidth, slotHeight: slotHeight, hangsFromNotch: hangsFromNotch)]
  }

  /// A notch slot is ATTACHED while the panel sits at its hangs-from-notch
  /// home (centred under the notch, slot top at the notch underside) within
  /// `attachSlop`; dragged off it the drop is DETACHED: the
  /// notch cover must not ride the drag, and its top corners round.
  static func attachedToNotch(
    frame: NSRect, screen: NSScreen?, slotWidth: CGFloat, slotHeight: CGFloat
  ) -> Bool {
    guard let screen else { return true }
    let home = origin(for: screen, slotWidth: slotWidth, slotHeight: slotHeight, hangsFromNotch: true)
    let size = size(for: screen, slotWidth: slotWidth, slotHeight: slotHeight)
    return abs(frame.minX - home.x) <= attachSlop
      && abs(frame.maxY - (home.y + size.height)) <= attachSlop
  }

  static func lensTopInset(for screen: NSScreen) -> CGFloat {
    let lensTop = origin(for: screen).y + size(for: screen).height - lensPadding
    return max(0, screen.visibleFrame.maxY - lensTop)
  }

  static let anchorFileName = "lens-panel.json"
  private let panel: NSPanel
  private let view: MuteBubbleView
  private let root: URL
  private(set) var anchor: PanelAnchor?
  var onMoved: (() -> Void)?
  var onFaceChanged: (() -> Void)?

  var onToggle: (() -> Void)? {
    get { view.onToggle }
    set { view.onToggle = newValue }
  }

  var onGesture: ((AvatarClickGesture) -> Void)?
  /// a diagnostic line per click: how many fingers, and from where.
  var onProbe: ((String) -> Void)?

  /// the gesture is the number of fingers the click carried (1-finger click,
  /// 2-finger click, …), or the modifier that was held; a modifier wins over the count.
  func dispatchClick(flags: NSEvent.ModifierFlags, fingers: Int = 1) {
    let gesture = AvatarClickGesture.gesture(fingers: fingers, flags: flags)
    probe(fingers)
    if let onGesture {
      onGesture(gesture)
    } else if gesture == .fingers(1) && flags.isEmpty {
      onToggle?()
    }
  }

  /// a plain right click on the avatar is its own bindable gesture; the
  /// touch count of the click decides which finger-count row answers it (2 by default).
  func dispatchRightClick(fingers: Int = 2) {
    probe(fingers)
    onGesture?(AvatarClickGesture.gesture(fingers: fingers))
  }

  private func probe(_ fingers: Int) {
    onProbe?("avatar: click — \(fingers) finger(s) · \(view.clickFingersSource)")
  }

  init(root: URL = SkysuitPaths.root()) {
    self.root = root
    let screen = NSScreen.main ?? NSScreen.screens[0]
    let size = MuteBubblePanel.size(for: screen)
    let saved = PanelAnchor.read(dir: AgentStatusFile.dataDir(root: root), fileName: Self.anchorFileName)
    anchor = saved
    let origin = saved.map {
      $0.clamped(size: size, screen: screen.frame).frame(size: size).origin
    } ?? MuteBubblePanel.origin(for: screen)

    let panel = LensPanel(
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

    let view = MuteBubbleView(frame: NSRect(origin: .zero, size: size))
    panel.contentView = view
    self.panel = panel
    self.view = view
    panel.onTrace = { [weak self] line in self?.onProbe?(line) }
    view.onClickModifiers = { [weak self] flags in
      self?.dispatchClick(flags: flags, fingers: view.clickFingers)
    }
    view.onClickFlags = { [weak self] flags in
      self?.dispatchClick(flags: flags, fingers: view.clickFingers)
    }
    view.onRightClick = { [weak self] fingers in self?.dispatchRightClick(fingers: fingers) }
    view.onMoved = { [weak self] in
      guard let self else { return }
      self.anchor = PanelAnchor.of(self.panel.frame)
      self.onMoved?()
    }
    view.onDragged = { [weak self] in self?.saveAnchor() }
    view.onMagnetized = { [weak self] proposed in self?.magnetizedOrigin(proposed) ?? proposed }
    view.onDragTrace = { [weak self] line in self?.onProbe?(line) }
  }

  /// Snap a dragged origin onto the nearest hotspot it is inside.
  func magnetizedOrigin(_ proposed: NSPoint) -> NSPoint {
    guard let screen = panel.screen ?? NSScreen.main ?? NSScreen.screens.first else { return proposed }
    let w = MuteBubblePanel.activeSlotWidth ?? MuteBubblePanel.lensDiameter(for: screen)
    let h = MuteBubblePanel.activeSlotHeight ?? w
    for home in MuteBubblePanel.hotspotOrigins(
      for: screen, slotWidth: w, slotHeight: h, hangsFromNotch: MuteBubblePanel.activeHangsFromNotch)
    where hypot(proposed.x - home.x, proposed.y - home.y) <= MuteBubblePanel.magnetRadius {
      return home
    }
    return proposed
  }

  private func saveAnchor() {
    anchor = PanelAnchor.of(panel.frame)
    guard let anchor else { return }
    PanelAnchor.write(anchor, dir: AgentStatusFile.dataDir(root: root), fileName: Self.anchorFileName)
  }

  func show() { panel.orderFrontRegardless() }
  func hide() { panel.orderOut(nil) }
  var frame: NSRect { panel.frame }
  var lensFrame: NSRect {
    panel.frame.insetBy(dx: MuteBubblePanel.lensPadding, dy: MuteBubblePanel.lensPadding)
  }

  var visibleFaceFrame: NSRect {
    VisibleFaceHitbox.faceRect(in: lensFrame, look: view.look, state: view.faceState) ?? lensFrame
  }

  func faceHit(_ point: NSPoint) -> Bool? {
    VisibleFaceHitbox.contains(
      point, in: lensFrame, look: view.look, state: view.faceState, morph: view.morphNow)
  }

  func acceptsClick(at screenPoint: NSPoint) -> Bool {
    let inWindow = panel.convertPoint(fromScreen: screenPoint)
    return view.isClickTarget(view.convert(inWindow, from: nil))
  }

  private(set) var clickThrough = false

  func setClickThrough(_ through: Bool) {
    guard through != clickThrough else { return }
    clickThrough = through
    panel.ignoresMouseEvents = through
  }

  func setMuted(_ muted: Bool) {
    view.isMuted = muted
    view.needsDisplay = true
    onFaceChanged?()
  }
  func apply(look: SkinLook) {
    view.look = look
    if let screen = panel.screen ?? NSScreen.main ?? NSScreen.screens.first {
      let slot = MuteBubblePanel.slotWidth(for: look, screen: screen)
      let h = MuteBubblePanel.slotHeight(for: look, screen: screen)
      setSlotWidth(slot, slotHeight: h, screen: screen, hangsFromNotch: MuteBubblePanel.declaresSlot(look.slot))
    }
    view.needsDisplay = true
  }

  func setSlotWidth(_ width: CGFloat, slotHeight: CGFloat? = nil, screen: NSScreen? = nil, hangsFromNotch: Bool = true) {
    let screen = screen ?? panel.screen ?? NSScreen.main ?? NSScreen.screens.first
    let height = (slotHeight ?? width).rounded()
    let size = MuteBubblePanel.size(for: screen, slotWidth: width, slotHeight: height)
    guard panel.frame.size != size else {
      MuteBubblePanel.activeSlotWidth = width
      MuteBubblePanel.activeSlotHeight = height
      MuteBubblePanel.activeHangsFromNotch = hangsFromNotch
      onFaceChanged?()
      return
    }
    let oldSlot = panel.frame.insetBy(dx: MuteBubblePanel.lensPadding, dy: MuteBubblePanel.lensPadding)
    let origin: NSPoint
    if let a = anchor, isDragged(a, screen: screen, slotWidth: width, slotHeight: height, hangsFromNotch: hangsFromNotch) {
      origin = a.frame(size: size).origin
    } else if let screen {
      if anchor != nil { anchor = nil }
      origin = MuteBubblePanel.origin(for: screen, slotWidth: width, slotHeight: height, hangsFromNotch: hangsFromNotch)
    } else {
      origin = NSPoint(x: oldSlot.midX - size.width / 2, y: oldSlot.maxY + MuteBubblePanel.lensPadding - size.height)
    }
    panel.setFrame(NSRect(origin: origin, size: size), display: true)
    view.frame = NSRect(origin: .zero, size: size)
    MuteBubblePanel.activeSlotWidth = width
    MuteBubblePanel.activeSlotHeight = height
    MuteBubblePanel.activeHangsFromNotch = hangsFromNotch
    onMoved?()
  }

  private func isDragged(
    _ a: PanelAnchor, screen: NSScreen?, slotWidth: CGFloat, slotHeight: CGFloat, hangsFromNotch: Bool
  ) -> Bool {
    let s = screen ?? NSScreen.main ?? NSScreen.screens.first
    guard let s else { return true }
    let defOrigin = MuteBubblePanel.origin(
      for: s, slotWidth: slotWidth, slotHeight: slotHeight, hangsFromNotch: hangsFromNotch)
    let defSize = MuteBubblePanel.size(for: s, slotWidth: slotWidth, slotHeight: slotHeight)
    let def = PanelAnchor.of(NSRect(origin: defOrigin, size: defSize))
    let slop: CGFloat = 6
    return abs(CGFloat(a.x) - CGFloat(def.x)) > slop || abs(CGFloat(a.top) - CGFloat(def.top)) > slop
  }

  @discardableResult
  func resetAnchor() -> NSRect? {
    let url = PanelAnchor.path(dir: AgentStatusFile.dataDir(root: root), fileName: Self.anchorFileName)
    if FileManager.default.fileExists(atPath: url.path) {
      try? FileManager.default.removeItem(at: url)
    }
    anchor = nil
    guard let screen = panel.screen ?? NSScreen.main ?? NSScreen.screens.first else { return nil }
    let width = MuteBubblePanel.activeSlotWidth ?? MuteBubblePanel.lensDiameter(for: screen)
    let height = MuteBubblePanel.activeSlotHeight ?? width
    let size = MuteBubblePanel.size(for: screen, slotWidth: width, slotHeight: height)
    let origin = MuteBubblePanel.origin(
      for: screen, slotWidth: width, slotHeight: height,
      hangsFromNotch: MuteBubblePanel.activeHangsFromNotch)
    panel.setFrame(NSRect(origin: origin, size: size), display: true)
    view.frame = NSRect(origin: .zero, size: size)
    onMoved?()
    return panel.frame
  }
  func setLevel(_ level: Double) {
    view.level = level
  }
  func setPhase(_ phase: Double) {
    view.phase = phase
    view.needsDisplay = true
  }
  func setHoverU(_ u: Double?) {
    if view.hoverU != u { view.hoverU = u; view.needsDisplay = true }
  }
  func setFocus(_ focus: Double) {
    view.focus = max(0, min(1, focus))
    view.needsDisplay = true
  }
  func setState(_ state: String) {
    view.agentState = state
    view.needsDisplay = true
    onFaceChanged?()
  }
  func setAgent(state: String?, tool: String?) {
    view.agentState = state
    view.agentTool = tool
    view.needsDisplay = true
    onFaceChanged?()
  }
}

final class LensPanel: NSPanel {
  var onTrace: ((String) -> Void)?

  override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
    frameRect
  }

  /// a click that never reaches the view (or reaches it when it
  /// should not) is invisible without this: log each mouse-down the panel saw.
  override func sendEvent(_ event: NSEvent) {
    if event.type == .leftMouseDown || event.type == .rightMouseDown {
      let p = event.locationInWindow
      let hit = contentView?.hitTest(p)
      let hitName = hit.map { String(describing: type(of: $0)) } ?? "nil"
      onTrace?(
        "event: \(event.type == .leftMouseDown ? "leftMouseDown" : "rightMouseDown") at=(\(Int(p.x)),\(Int(p.y))) hit=\(hitName) key=\(isKeyWindow) active=\(NSApp.isActive) accepts=\(contentView?.acceptsFirstMouse(for: event) ?? false) ignoresMouse=\(ignoresMouseEvents)"
      )
    }
    super.sendEvent(event)
  }
}

final class MuteBubbleView: DraggablePanelView {
  var isMuted = true
  var agentState: String?
  var agentTool: String?
  var level: Double = 0
  var phase: Double = 0
  var focus: Double = SkinGlyph.defaultFocus
  var look = SkinLook(skin: nil)
  var onToggle: (() -> Void)?
  var onClickFlags: ((NSEvent.ModifierFlags) -> Void)?
  var onRightClick: ((Int) -> Void)?
  var hoverU: Double?

  /// how many fingers the click in flight carried on the trackpad, taken at
  /// mouse-down because the fingers may already be lifting by mouse-up.
  private(set) var clickFingers = 1

  /// The touches the trackpad reported while the click went down, when the event itself
  /// carries none (kept from touchesBegan/Moved/Ended so a newer OS that strips them from
  /// mouse events still leaves a count).
  private var trackedTouches = Set<ObjectIdentifier>()

  var faceState: String { BubblePresentation.state(agent: agentState, muted: isMuted) }

  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    // Indirect trackpad touches — the only way a click can know how many fingers made it.
    allowedTouchTypes = [.indirect]
  }

  required init?(coder: NSCoder) {
    super.init(coder: coder)
    allowedTouchTypes = [.indirect]
  }

  private func touchID(_ touch: NSTouch) -> ObjectIdentifier {
    ObjectIdentifier(touch.identity as AnyObject)
  }

  override func touchesBegan(with event: NSEvent) {
    for touch in event.touches(matching: .touching, in: self) { trackedTouches.insert(touchID(touch)) }
    super.touchesBegan(with: event)
  }

  override func touchesEnded(with event: NSEvent) {
    for touch in event.touches(matching: .ended, in: self) { trackedTouches.remove(touchID(touch)) }
    super.touchesEnded(with: event)
  }

  override func touchesCancelled(with event: NSEvent) {
    trackedTouches.removeAll()
    super.touchesCancelled(with: event)
  }

  /// Where the finger count came from — logged beside the click so the log says whether the
  /// touch data reached us or the 1/2 fallback answered.
  private(set) var clickFingersSource = "fallback"

  /// The fingers on the touchpad for this click: the event's own touches first, then the
  /// trackpad's contact frames (TrackpadTouches — AppKit's touches never reach this panel),
  /// then the tracked set, then the old shape (1 for a left click, 2 for a right click).
  func fingers(for event: NSEvent, fallback: Int) -> Int {
    // `touches(matching:in:)` is only valid for a touch/gesture event — on a
    // mouse event AppKit raises NSInternalInconsistencyException ("Invalid message sent to
    // event"), which unwound out of mouseDown/mouseUp and aborted the whole click before it
    // could dispatch (2.17/2.18: no gesture fired at all). Ask only when the event carries
    // touches; a plain click gets its count from the trackpad frames below.
    switch event.type {
    case .gesture, .directTouch:
      let inEvent = event.touches(matching: .touching, in: self).count
      if inEvent > 0 {
        clickFingersSource = "touch-event"
        return inEvent
      }
    default:
      break
    }
    let trackpad = TrackpadTouches.shared.recentFingers
    if trackpad > 0 {
      clickFingersSource = "trackpad"
      return trackpad
    }
    if !trackedTouches.isEmpty {
      clickFingersSource = "tracked"
      return trackedTouches.count
    }
    // the contact-frame feed can go silent while its devices still list —
    // re-register them so the NEXT click reads the trackpad again (throttled in rescan()).
    TrackpadTouches.shared.rescan()
    clickFingersSource = "fallback (\(TrackpadTouches.shared.diagnostics))"
    return fallback
  }

  override func mouseDown(with event: NSEvent) {
    onDragTrace?("mouseDown entry")
    clickFingers = fingers(for: event, fallback: 1)
    super.mouseDown(with: event)
  }

  override func mouseUp(with event: NSEvent) {
    // the panel's mouse-down is not always delivered to this view
    // (0.2.15/0.2.16 trace: LensPanel.sendEvent saw leftMouseDown hit the view, mouseDown
    // never ran, the mouse-up did) — read the finger count here too so a skipped
    // mouse-down cannot leave the count at the 1-finger fallback.
    clickFingers = fingers(for: event, fallback: clickFingers)
    super.mouseUp(with: event)
  }

  private var faceMorph: Double = -1
  private var faceMorphVel: Double = 0
  private var lastMorphAt: Date = .distantPast

  var morphNow: Double { faceMorph }

  func stepFaceMorph(now: Date = Date()) -> Double {
    let target: Double = (look.faceExpands && BubblePresentation.isAwake(faceState)) ? 1 : 0
    if faceMorph < 0 {
      faceMorph = target
      faceMorphVel = 0
      lastMorphAt = now
      return faceMorph
    }
    let dt = min(0.05, max(0.001, now.timeIntervalSince(lastMorphAt)))
    lastMorphAt = now
    if abs(faceMorph - target) < 0.0005 && abs(faceMorphVel) < 0.005 {
      faceMorph = target
      faceMorphVel = 0
      return faceMorph
    }
    let k = 170.0, c = 21.0
    let acc = -k * (faceMorph - target) - c * faceMorphVel
    faceMorphVel += acc * dt
    faceMorph += faceMorphVel * dt
    if faceMorph < -0.05 { faceMorph = -0.05; faceMorphVel = 0 }
    if faceMorph > 1.08 { faceMorph = 1.08; faceMorphVel = 0 }
    return faceMorph
  }

  private var detachMorph: Double = 0
  private var detachVel: Double = 0
  private var lastDetachAt: Date = .distantPast

  /// 0 = attached to the notch (straight top edge), 1 = detached (the resting
  /// drop's top corners round like its bottom ones). A soft spring, so the
  /// rounding overshoots slightly — elastic on detach and on re-attach
  ///.
  func stepDetach(attached: Bool, now: Date = Date()) -> Double {
    let target: Double = attached ? 0 : 1
    if lastDetachAt == .distantPast {
      detachMorph = target
      detachVel = 0
      lastDetachAt = now
      return detachMorph
    }
    let dt = min(0.05, max(0.001, now.timeIntervalSince(lastDetachAt)))
    lastDetachAt = now
    if abs(detachMorph - target) < 0.0005 && abs(detachVel) < 0.005 {
      detachMorph = target
      detachVel = 0
      return detachMorph
    }
    let k = 150.0, c = 13.0
    let acc = -k * (detachMorph - target) - c * detachVel
    detachVel += acc * dt
    detachMorph += detachVel * dt
    if detachMorph < -0.15 { detachMorph = -0.15; detachVel = 0 }
    if detachMorph > 1.30 { detachMorph = 1.30; detachVel = 0 }
    return detachMorph
  }

  override func draw(_ dirtyRect: NSRect) {
    guard let ctx = NSGraphicsContext.current?.cgContext else { return }
    let morph = stepFaceMorph()
    let screen = window?.screen ?? NSScreen.main ?? NSScreen.screens.first
    let slotW = MuteBubblePanel.slotWidth(for: look, screen: screen)
    let slotH = MuteBubblePanel.slotHeight(for: look, screen: screen)
    let notchSkin = MuteBubblePanel.declaresSlot(look.slot)
    let attached =
      !notchSkin
      || window.map {
        MuteBubblePanel.attachedToNotch(
          frame: $0.frame, screen: screen, slotWidth: slotW, slotHeight: slotH)
      } ?? true
    let detach = stepDetach(attached: attached)
    // the notch cover is drawn only while the slot sits at its notch
    // 
    let notch = attached ? window.flatMap { NotchGeometry.about(screen: screen, panelFrame: $0.frame) } : nil
    SkinGlyph.draw(
      in: ctx,
      rect: bounds.insetBy(dx: MuteBubblePanel.lensPadding, dy: MuteBubblePanel.lensPadding),
      look: look,
      state: faceState,
      level: level,
      phase: phase,
      focus: focus,
      muted: isMuted,
      notch: notch,
      morph: morph,
      hoverU: hoverU.map { CGFloat($0) },
      topCorner: CGFloat(detach)
    )
  }

  func isClickTarget(_ point: NSPoint) -> Bool {
    let slot = bounds.insetBy(dx: MuteBubblePanel.lensPadding, dy: MuteBubblePanel.lensPadding)
    if let faceDraws = VisibleFaceHitbox.contains(point, in: slot, look: look, state: faceState, morph: morphNow) {
      return faceDraws
    }
    if slot.height > slot.width + 1 {
      let screen = window?.screen ?? NSScreen.main ?? NSScreen.screens.first
      let w = max(slot.width, MuteBubblePanel.notchWidth(for: screen) ?? slot.width)
      let pod = NSRect(x: slot.midX - w / 2, y: slot.minY, width: w, height: slot.height)
      return pod.contains(point)
    }
    if slot.height < slot.width - 1 {
      let screen = window?.screen ?? NSScreen.main ?? NSScreen.screens.first
      let podW = min(slot.width, MuteBubblePanel.notchWidth(for: screen) ?? slot.height)
      let pod = NSRect(x: slot.midX - podW / 2, y: slot.minY, width: podW, height: slot.height)
      return pod.contains(point)
    }
    let c = CGPoint(x: bounds.midX, y: bounds.midY)
    let r = min(bounds.width, bounds.height) / 2 - MuteBubblePanel.lensPadding
    return hypot(point.x - c.x, point.y - c.y) <= r
  }

  override func hitTest(_ point: NSPoint) -> NSView? {
    isClickTarget(point) ? self : nil
  }

  override func rightMouseDown(with event: NSEvent) {
    clickFingers = fingers(for: event, fallback: 2)
    if event.modifierFlags.contains(.control) {
      onClickFlags?(event.modifierFlags)
      return
    }
    guard isClickTarget(convert(event.locationInWindow, from: nil)) else {
      super.rightMouseDown(with: event)
      return
    }
    onRightClick?(clickFingers)
  }

  override var acceptsFirstResponder: Bool { true }
}
