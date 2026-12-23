import AppKit
import ApplicationServices

/// THE WORKBAR'S WINDOW CLAMP.
///
/// macOS gives a third-party app no way to declare a reserved strip: the menubar's
/// drag clamp lives in the WindowServer and `NSScreen.visibleFrame` is readonly. So
/// the bar does at the Accessibility level what the menubar does at the server's: it
/// watches other apps' standard windows and, when one's top edge slides under the
/// bar, pushes it back down to the bar's bottom edge — a window sized to fill the
/// screen (zoom / maximize) is shrunk from the top so its bottom edge stays put.
///
/// Pure geometry lives in `WorkbarWindowClamp` so the arithmetic is tested without
/// a live window server.
enum WorkbarWindowClamp {
  /// The geometry the clamp needs, in AX screen coordinates (origin: top-left of the
  /// primary screen; y grows downward).
  struct Geometry: Equatable {
    /// the strip's bottom edge — no window's top edge may rise above it
    var barBottom: CGFloat
    /// the usable bottom of the strip's screen (the dock's top) — a window whose
    /// bottom sits here is one that was sized to fill the screen
    var visibleBottom: CGFloat
  }

  /// Resolve the AX-coordinate geometry from AppKit's own rects. `primary` is the
  /// screen whose bottom-left corner is the global origin (AX y = 0 is its top).
  static func geometry(barFrame: NSRect, screen: NSScreen, primary: NSScreen) -> Geometry {
    geometry(barFrame: barFrame, visibleFrame: screen.visibleFrame, primaryHeight: primary.frame.maxY)
  }

  /// The same arithmetic on plain rects (what the tests read).
  static func geometry(barFrame: NSRect, visibleFrame: NSRect, primaryHeight: CGFloat) -> Geometry {
    Geometry(
      barBottom: primaryHeight - barFrame.minY,
      visibleBottom: primaryHeight - visibleFrame.minY)
  }

  /// nil = the window is clear of the strip (nothing to do).
  /// Otherwise the frame it should have: same x/width, top edge at the bar's bottom.
  static func clamped(
    window: CGRect, barBottom: CGFloat, visibleBottom: CGFloat, minHeight: CGFloat = 120
  ) -> CGRect? {
    guard window.width > 0, window.height > 0, window.minY < barBottom else { return nil }
    // a window whose bottom edge sits at/below the usable bottom was sized to fill the
    // screen (zoom / maximize): keep the bottom where it is and take the height out of
    // the top
    if window.maxY >= visibleBottom - 1, window.maxY - barBottom >= minHeight {
      return CGRect(
        x: window.minX, y: barBottom, width: window.width, height: window.maxY - barBottom)
    }
    // otherwise it is being moved: translate it down to the bar's bottom, same size
    return CGRect(x: window.minX, y: barBottom, width: window.width, height: window.height)
  }
}

/// The live keeper: an AXObserver per regular app, clamping each standard window as it
/// moves, resizes or is created. Only runs while the bar is on screen.
final class WorkbarWindowKeeper {
  private let geometry: () -> WorkbarWindowClamp.Geometry?
  private let log: (String) -> Void
  private var observers: [pid_t: AXObserver] = [:]
  private var tokens: [NSObjectProtocol] = []
  private var lastLog: [pid_t: CFTimeInterval] = [:]
  private(set) var active = false

  init(
    geometry: @escaping () -> WorkbarWindowClamp.Geometry?,
    log: @escaping (String) -> Void = { _ in }
  ) {
    self.geometry = geometry
    self.log = log
  }

  func start() {
    guard !active else { return }
    guard AXIsProcessTrusted() else {
      log("workbar: window clamp off — Accessibility not granted yet")
      return
    }
    active = true
    let ws = NSWorkspace.shared.notificationCenter
    tokens.append(
      ws.addObserver(
        forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main
      ) { [weak self] note in
        guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
        else { return }
        self?.observe(pid: app.processIdentifier)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
          self?.sweep(pid: app.processIdentifier)
        }
      })
    tokens.append(
      ws.addObserver(
        forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main
      ) { [weak self] note in
        guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
        else { return }
        self?.drop(pid: app.processIdentifier)
      })
    tokens.append(
      ws.addObserver(
        forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
      ) { [weak self] note in
        guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
        else { return }
        self?.sweep(pid: app.processIdentifier)
      })
    for app in NSWorkspace.shared.runningApplications where app.processIdentifier != getpid() {
      observe(pid: app.processIdentifier)
    }
    sweepAll()
    log("workbar: window clamp on — windows stop at the bar's bottom edge")
  }

  func stop() {
    guard active else { return }
    active = false
    let ws = NSWorkspace.shared.notificationCenter
    for token in tokens { ws.removeObserver(token) }
    tokens.removeAll()
    for (_, observer) in observers {
      CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .defaultMode)
    }
    observers.removeAll()
  }

  // MARK: observers

  private func observe(pid: pid_t) {
    guard active, pid > 0, pid != getpid(), observers[pid] == nil else { return }
    guard let app = NSRunningApplication(processIdentifier: pid),
      app.activationPolicy == .regular
    else { return }
    var observer: AXObserver?
    let err = AXObserverCreate(pid, workbarKeeperCallback, &observer)
    guard err == .success, let observer else { return }
    let element = AXUIElementCreateApplication(pid)
    let refcon = Unmanaged.passUnretained(self).toOpaque()
    for note in [
      kAXWindowMovedNotification, kAXWindowResizedNotification, kAXWindowCreatedNotification,
    ] {
      AXObserverAddNotification(observer, element, note as CFString, refcon)
    }
    CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .defaultMode)
    observers[pid] = observer
  }

  private func drop(pid: pid_t) {
    guard let observer = observers.removeValue(forKey: pid) else { return }
    CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .defaultMode)
  }

  // MARK: clamping

  fileprivate func notified(element: AXUIElement, notification: String) {
    guard active else { return }
    var pid: pid_t = 0
    AXUIElementGetPid(element, &pid)
    if pid == getpid() { return }
    clamp(element: element, pid: pid)
    if notification == kAXWindowCreatedNotification as String {
      // a brand-new window has no final frame yet — look again once it has settled
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
        guard let self, self.active else { return }
        self.clamp(element: element, pid: pid)
      }
    }
  }

  private func sweepAll() {
    for app in NSWorkspace.shared.runningApplications where app.processIdentifier != getpid() {
      sweep(pid: app.processIdentifier)
    }
  }

  private func sweep(pid: pid_t) {
    guard active, pid > 0, pid != getpid() else { return }
    clamp(element: AXUIElementCreateApplication(pid), pid: pid)
  }

  /// Clamp the window the notification names, or every window of the app element.
  private func clamp(element: AXUIElement, pid: pid_t) {
    guard active, pid != getpid(), let geo = geometry() else { return }
    let role = stringAttribute(element, kAXRoleAttribute as String)
    if role == kAXWindowRole as String {
      clampWindow(element, pid: pid, geo: geo)
    } else if role == kAXApplicationRole as String {
      for window in windowElements(element) { clampWindow(window, pid: pid, geo: geo) }
    }
  }

  private func clampWindow(_ element: AXUIElement, pid: pid_t, geo: WorkbarWindowClamp.Geometry) {
    // only ordinary app windows (dialogs, panels, menus keep their own placement)
    if let subrole = stringAttribute(element, kAXSubroleAttribute as String),
      subrole != kAXStandardWindowSubrole as String
    { return }
    if boolAttribute(element, kAXMinimizedAttribute as String) { return }
    if boolAttribute(element, "AXFullScreen") { return }
    guard let frame = frame(of: element) else { return }
    guard
      let next = WorkbarWindowClamp.clamped(
        window: frame, barBottom: geo.barBottom, visibleBottom: geo.visibleBottom)
    else { return }
    if next.origin.y != frame.origin.y {
      let now = CACurrentMediaTime()
      if now - (lastLog[pid] ?? 0) > 1.0 {
        lastLog[pid] = now
        let name = NSRunningApplication(processIdentifier: pid)?.localizedName ?? "pid \(pid)"
        log("workbar: clamp — \(name) top \(Int(frame.minY)) → \(Int(next.minY))")
      }
      setPosition(element, next.origin)
    }
    if next.size != frame.size { setSize(element, next.size) }
  }

  // MARK: AX plumbing

  private func windowElements(_ app: AXUIElement) -> [AXUIElement] {
    guard let value = attribute(app, kAXWindowsAttribute as String) else { return [] }
    return (value as? [AXUIElement]) ?? []
  }

  private func frame(of element: AXUIElement) -> CGRect? {
    guard let position = pointAttribute(element, kAXPositionAttribute as String),
      let size = sizeAttribute(element, kAXSizeAttribute as String)
    else { return nil }
    return CGRect(origin: position, size: size)
  }

  private func setPosition(_ element: AXUIElement, _ point: CGPoint) {
    var point = point
    guard let value = AXValueCreate(.cgPoint, &point) else { return }
    AXUIElementSetAttributeValue(element, kAXPositionAttribute as CFString, value)
  }

  private func setSize(_ element: AXUIElement, _ size: CGSize) {
    var size = size
    guard let value = AXValueCreate(.cgSize, &size) else { return }
    AXUIElementSetAttributeValue(element, kAXSizeAttribute as CFString, value)
  }

  private func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
    var value: CFTypeRef?
    guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else {
      return nil
    }
    return value
  }

  private func stringAttribute(_ element: AXUIElement, _ name: String) -> String? {
    attribute(element, name) as? String
  }

  private func boolAttribute(_ element: AXUIElement, _ name: String) -> Bool {
    (attribute(element, name) as? Bool) ?? false
  }

  private func pointAttribute(_ element: AXUIElement, _ name: String) -> CGPoint? {
    guard let value = attribute(element, name), CFGetTypeID(value) == AXValueGetTypeID() else {
      return nil
    }
    var point = CGPoint.zero
    guard AXValueGetValue(value as! AXValue, .cgPoint, &point) else { return nil }
    return point
  }

  private func sizeAttribute(_ element: AXUIElement, _ name: String) -> CGSize? {
    guard let value = attribute(element, name), CFGetTypeID(value) == AXValueGetTypeID() else {
      return nil
    }
    var size = CGSize.zero
    guard AXValueGetValue(value as! AXValue, .cgSize, &size) else { return nil }
    return size
  }
}

/// The C callback the observer calls; the keeper rides in the notification's refcon.
private func workbarKeeperCallback(
  _ observer: AXObserver, _ element: AXUIElement, _ notification: CFString,
  _ refcon: UnsafeMutableRawPointer?
) {
  guard let refcon else { return }
  let keeper = Unmanaged<WorkbarWindowKeeper>.fromOpaque(refcon).takeUnretainedValue()
  keeper.notified(element: element, notification: notification as String)
}
