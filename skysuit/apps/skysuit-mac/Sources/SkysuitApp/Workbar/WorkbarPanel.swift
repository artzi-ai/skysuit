import AppKit

/// The workbar's window: a borderless, non-activating panel one
/// menubar tall, directly under the macOS menu bar, full screen width. It never
/// takes key focus (clicks go to the bar, not to an activation) and sits above
/// ordinary windows but under the app's floating panels (the avatar).
final class WorkbarPanel {
  private let panel: NSPanel
  let view: WorkbarView
  private var theme: WorkbarTheme

  init(spec: WorkbarSpec, theme: WorkbarTheme = .default) {
    self.theme = theme
    let screen = NSScreen.main ?? NSScreen.screens.first
    let frame = screen.map { WorkbarLayout.barFrame(for: $0, height: theme.height.map { CGFloat($0) }) }
      ?? NSRect(x: 0, y: 0, width: 1200, height: 24)

    let panel = NSPanel(
      contentRect: frame,
      styleMask: [.borderless, .nonactivatingPanel],
      backing: .buffered,
      defer: false
    )
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.hasShadow = false
    // level 2: above ordinary app windows (normal = 0) so a dragged window slides
    // BEHIND the bar, but below the app's floating panels (floating = 3) — the avatar
    // hangs from the notch at this same band, so the face draws OVER the strip
    // 
    panel.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue - 1)
    panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
    panel.hidesOnDeactivate = false
    panel.isMovableByWindowBackground = false
    panel.becomesKeyOnlyIfNeeded = true
    panel.isReleasedWhenClosed = false
    panel.acceptsMouseMovedEvents = true

    // NO background behind the strip: the window is clear and the content view draws
    // only its items (and a fill when the theme explicitly names one), so the workbar
    // sits transparent over the desktop exactly the way the macOS menu bar does
    // (the suit 2026-12-25T11:13Z: "the work bar is not following suit in style to the
    // actual macOS menu bar … it has a black bar behind it, while the macOS menu bar
    // seems to be transparent"). The old NSVisualEffectView `.menu` material was
    // measured as an opaque light-grey band over a light wallpaper — not the menubar.
    let container = NSView(frame: NSRect(origin: .zero, size: frame.size))
    container.autoresizingMask = [.width, .height]

    let view = WorkbarView(frame: NSRect(origin: .zero, size: frame.size))
    view.autoresizingMask = [.width, .height]
    view.spec = spec
    view.theme = theme
    container.addSubview(view)
    panel.contentView = container

    self.panel = panel
    self.view = view
  }

  /// The resolved look (style override > skin palette > default): a themed
  /// background paints a fill, a themed height re-places the bar.
  func apply(theme: WorkbarTheme) {
    self.theme = theme
    view.theme = theme
    place()
  }

  var isVisible: Bool { panel.isVisible }
  var frame: NSRect { panel.frame }
  var screen: NSScreen? { panel.screen }

  func show() {
    place()
    panel.orderFrontRegardless()
  }

  func hide() { panel.orderOut(nil) }

  /// Full screen width, slightly shorter than the menu bar, right under it.
  func place() {
    guard let screen = NSScreen.main ?? NSScreen.screens.first else { return }
    let frame = WorkbarLayout.barFrame(for: screen, height: theme.height.map { CGFloat($0) })
    panel.setFrame(frame, display: true)
    view.frame = NSRect(origin: .zero, size: frame.size)
    view.needsDisplay = true
  }
}
