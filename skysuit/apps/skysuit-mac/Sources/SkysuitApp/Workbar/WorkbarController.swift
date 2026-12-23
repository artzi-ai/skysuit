import AppKit
import Foundation

/// THE WORKBAR: the app's own menubar-style strip under the macOS
/// menu bar. Its contents are the spec in `<data>/workbar.json` (the default: the
/// four toggles — computer use with its Mouse/Keyboard dropdown, computer vision,
/// mic, webcam). The bar is optional: `<data>/workbar-visible.json` remembers
/// whether it is shown, and the menubar icon menu's Workbar row flips it.
final class WorkbarController {
  private let root: URL
  private let log: (String) -> Void
  private let stateFor: (String) -> WorkbarItemState
  private let onActivate: (WorkbarItem) -> Void
  private let onOption: (WorkbarItem, WorkbarOption) -> Void
  /// A two-finger tap on a toggle: show/hide its HUD element.
  private let onHud: (WorkbarItem, WorkbarHud) -> Void
  /// the active skin's palette (nil = no skin — the app default look)
  private let skinPalette: () -> [String: String]?
  /// the active skin's own `workbar` style block (optional)
  private let skinStyle: () -> WorkbarStyle?

  private var panel: WorkbarPanel?
  private var keeper: WorkbarWindowKeeper?
  private var theme: WorkbarTheme
  private var watcher: FSWatcher?
  private var screenObserver: NSObjectProtocol?
  private var spec: WorkbarSpec
  private(set) var visible: Bool
  private var suppressed = false

  init(
    root: URL,
    skinPalette: @escaping () -> [String: String]? = { nil },
    skinStyle: @escaping () -> WorkbarStyle? = { nil },
    stateFor: @escaping (String) -> WorkbarItemState,
    onActivate: @escaping (WorkbarItem) -> Void,
    onOption: @escaping (WorkbarItem, WorkbarOption) -> Void,
    onHud: @escaping (WorkbarItem, WorkbarHud) -> Void = { _, _ in },
    log: @escaping (String) -> Void = { _ in }
  ) {
    self.root = root
    self.skinPalette = skinPalette
    self.skinStyle = skinStyle
    self.stateFor = stateFor
    self.onActivate = onActivate
    self.onOption = onOption
    self.onHud = onHud
    self.log = log
    let dir = AgentStatusFile.dataDir(root: root)
    self.visible = PanelVisibility.read(in: dir, fileName: PanelVisibility.workbarFileName)?.visible ?? true
    self.spec = WorkbarSpec.read(in: dir)
    self.theme = WorkbarTheme.resolve(
      override: spec.style, skin: skinStyle(), skinPalette: skinPalette())
  }

  private var dataDir: URL { AgentStatusFile.dataDir(root: root) }
  var isShown: Bool { panel?.isVisible ?? false }

  func start() {
    // seed the spec file so it is discoverable and editable
    if !FileManager.default.fileExists(atPath: WorkbarSpec.path(in: dataDir).path) {
      WorkbarSpec.write(.default, in: dataDir)
    }
    spec = WorkbarSpec.read(in: dataDir)

    theme = WorkbarTheme.resolve(
      override: spec.style, skin: skinStyle(), skinPalette: skinPalette())
    let p = WorkbarPanel(spec: spec, theme: theme)
    p.view.stateFor = stateFor
    p.view.onActivate = { [weak self] item in self?.onActivate(item) }
    p.view.onOption = { [weak self] item, option in self?.onOption(item, option) }
    p.view.onHud = { [weak self] item, hud in self?.onHud(item, hud) }
    panel = p
    p.place()
    if visible && !suppressed { p.show() }
    keeper = WorkbarWindowKeeper(
      geometry: { [weak self] in
        guard let self, let panel = self.panel,
          let screen = panel.screen ?? NSScreen.main ?? NSScreen.screens.first,
          let primary = NSScreen.screens.first
        else { return nil }
        return WorkbarWindowClamp.geometry(
          barFrame: panel.frame, screen: screen, primary: primary)
      },
      log: log)
    syncWindowClamp()

    watcher = FSWatcher(paths: [dataDir.path]) { [weak self] in self?.reloadSpec() }
    screenObserver = NotificationCenter.default.addObserver(
      forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
    ) { [weak self] _ in self?.panel?.place() }
    log("workbar: \(visible ? "shown" : "hidden") — \(spec.items.count) item(s)")
  }

  func reloadSpec() {
    let next = WorkbarSpec.read(in: dataDir)
    guard next != spec else { return }
    spec = next
    panel?.view.spec = next
    refreshTheme()
    panel?.place()
    syncWindowClamp()
    log("workbar: spec reloaded — \(next.items.count) item(s)")
  }

  /// The window clamp follows the bar: on while the bar is on screen (and the spec
  /// allows it), off the moment it is hidden or suppressed.
  private func syncWindowClamp() {
    if visible && !suppressed && spec.clampWindows {
      keeper?.start()
    } else {
      keeper?.stop()
    }
  }

  /// Re-resolve the look after a skin change (or a spec edit): style override >
  /// the active skin's palette > the app default.
  func refreshTheme() {
    let next = WorkbarTheme.resolve(
      override: spec.style, skin: skinStyle(), skinPalette: skinPalette())
    guard next != theme else { return }
    theme = next
    panel?.apply(theme: next)
  }

  /// Repaint from the live gates (mic · vision · webcam · computer use).
  func refresh() {
    panel?.view.needsDisplay = true
  }

  @discardableResult
  func toggleVisible() -> Bool {
    setVisible(!visible)
    return visible
  }

  func setVisible(_ on: Bool) {
    visible = on
    PanelVisibility.write(in: dataDir, visible: on, fileName: PanelVisibility.workbarFileName)
    if on {
      if !suppressed { panel?.show() }
    } else {
      panel?.hide()
    }
    syncWindowClamp()
    log(on ? "workbar: shown" : "workbar: hidden")
  }

  /// Clean mode / disable hides the bar without touching the wearer's setting.
  func setSuppressed(_ on: Bool) {
    guard on != suppressed else { return }
    suppressed = on
    if on {
      panel?.hide()
    } else if visible {
      panel?.show()
    }
    syncWindowClamp()
  }
}
