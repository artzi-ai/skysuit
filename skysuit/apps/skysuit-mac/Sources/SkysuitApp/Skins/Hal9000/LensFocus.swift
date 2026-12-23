import AppKit
import Foundation

struct LensFocusFeed: Codable {
  let at: String?
  let focus: Double
}

final class LensFocusController {
  let root: URL
  private let log: (String) -> Void
  private var watcher: FSWatcher?
  private(set) var focus: Double = SkinGlyph.defaultFocus
  var onChange: ((Double) -> Void)?

  init(root: URL, log: @escaping (String) -> Void = { _ in }) {
    self.root = root
    self.log = log
  }

  var dir: URL { AgentStatusFile.dataDir(root: root) }
  var file: URL { dir.appendingPathComponent("lens.json") }

  func reload() {
    guard let data = try? Data(contentsOf: file),
      let feed = try? JSONDecoder().decode(LensFocusFeed.self, from: data)
    else { return }
    let next = max(0, min(1, feed.focus))
    guard abs(next - focus) > 0.0001 else { return }
    focus = next
    log(String(format: "lens focus: %.2f (lens.json)", next))
    onChange?(next)
  }

  func startWatching() {
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    watcher = FSWatcher(paths: [dir.path], debounce: 0.01) { [weak self] in self?.reload() }
    reload()
  }

  func stopWatching() {
    watcher?.stop()
    watcher = nil
  }
}

enum LensEase {
  static let tau: TimeInterval = 0.12

  static func step(current: Double, target: Double, dt: TimeInterval) -> Double {
    guard dt > 0 else { return current }
    let k = 1 - exp(-dt / tau)
    return max(0, min(1, current + (target - current) * k))
  }
}

enum LensCLI {
  static func run(_ args: [String]) -> Int32? {
    guard args.contains("--lens") else { return nil }
    let root = SkysuitPaths.root()
    let screen = NSScreen.main ?? NSScreen.screens.first
    let notch = MuteBubblePanel.notchWidth(for: screen)
    let d = MuteBubblePanel.lensDiameter(for: screen)
    let cfg = SkinController.readConfig(root: root)
    var pool: [String: SkinManifest] = [:]
    for (id, skin) in Skins.loadDir(root.appendingPathComponent("skysuit/packages/skins/examples")) { pool[id] = skin }
    for (id, skin) in Skins.loadDir(root.appendingPathComponent(cfg.skinsDir)) { pool[id] = skin }
    let dataDir = SkysuitPaths.dataDir(root: root, configDataDir: cfg.dataDir)
    let pick = SkinController.readPick(dataDir.appendingPathComponent("skin-pick.json"))
    let active = Skins.resolve(Skins.parseMix(pick ?? cfg.skin), pool: pool)
    let look = SkinLook(skin: active)
    let slot = MuteBubblePanel.slotWidth(for: look, screen: screen)
    let slotH = MuteBubblePanel.slotHeight(for: look, screen: screen)
    let controller = LensFocusController(root: root)
    controller.reload()
    let source = FileManager.default.fileExists(atPath: controller.file.path) ? "lens.json" : "default"
    print(
      String(
        format: "avatar slot %.0f×%.0f (%@) · lens %.0f×%.0f · notch %@ · focus %.2f (%@)",
        slot, slotH, active?.id ?? "default",
        d, d,
        notch.map { String(format: "%.0f pt", $0) } ?? "none",
        controller.focus,
        source
      )
    )
    return 0
  }
}
