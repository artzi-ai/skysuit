import AppKit

struct PanelAnchor: Codable, Equatable {
  let x: Double
  let top: Double

  static func of(_ frame: NSRect) -> PanelAnchor {
    PanelAnchor(x: Double(frame.minX), top: Double(frame.maxY))
  }

  func frame(size: NSSize) -> NSRect {
    NSRect(x: CGFloat(x), y: CGFloat(top) - size.height, width: size.width, height: size.height)
  }

  func clamped(size: NSSize, screen: NSRect, keep: CGFloat = 48) -> PanelAnchor {
    let kx = min(keep, size.width)
    let ky = min(keep, size.height)
    let minX = screen.minX - size.width + kx
    let maxX = screen.maxX - kx
    let minTop = screen.minY + ky
    let maxTop = screen.maxY - ky + size.height
    return PanelAnchor(
      x: Double(min(max(CGFloat(x), minX), maxX)),
      top: Double(min(max(CGFloat(top), minTop), maxTop)))
  }

  static func path(dir: URL, fileName: String) -> URL {
    dir.appendingPathComponent(fileName)
  }

  static func read(dir: URL, fileName: String) -> PanelAnchor? {
    guard let data = try? Data(contentsOf: path(dir: dir, fileName: fileName)),
      let a = try? JSONDecoder().decode(PanelAnchor.self, from: data),
      a.x.isFinite, a.top.isFinite
    else { return nil }
    return a
  }

  static func write(_ anchor: PanelAnchor, dir: URL, fileName: String) {
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    guard let data = try? JSONEncoder().encode(anchor) else { return }
    try? data.write(to: path(dir: dir, fileName: fileName), options: .atomic)
  }
}

class DraggablePanelView: NSView {
  var onDragged: (() -> Void)?
  var onMoved: (() -> Void)?
  var onClick: (() -> Void)?
  var onClickModifiers: ((NSEvent.ModifierFlags) -> Void)?
  var onClickAt: ((NSPoint) -> Void)?
  /// Magnetic hotspots: handed the origin a drag wants,
  /// returns the origin to use — a proposed origin inside a hotspot's pull
  /// snaps onto the hotspot (the avatar's home under the notch).
  var onMagnetized: ((NSPoint) -> NSPoint)?
  /// Drag trace: the numbers of a drag — the cursor at mouse-down
  /// and (proposed → applied) for each dragged event, so a jump can be read back.
  var onDragTrace: ((String) -> Void)?

  static let dragSlop: CGFloat = 3

  private var startMouse: NSPoint = .zero
  private var startOrigin: NSPoint = .zero
  private var dragging = false
  /// True once a mouseDown has seeded the drag. A drag can
  /// arrive with NO mouseDown — the press fell while the panel was click-through
  /// and the view never saw it — so mouseDragged seeds itself instead of
  /// dragging from a (0,0) start (which set the window origin to the cursor).
  private var seeded = false

  override var acceptsFirstResponder: Bool { true }
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

  override func mouseDown(with event: NSEvent) {
    startMouse = NSEvent.mouseLocation
    startOrigin = window?.frame.origin ?? .zero
    dragging = false
    seeded = true
    onDragTrace?(
      "drag: down mouse=(\(Int(startMouse.x)),\(Int(startMouse.y))) origin=(\(Int(startOrigin.x)),\(Int(startOrigin.y)))"
    )
  }

  override func mouseDragged(with event: NSEvent) {
    guard let window else { return }
    let now = NSEvent.mouseLocation
    if !seeded {
      // no mouseDown reached this view (the press landed on a
      // click-through pixel) — seed from THIS event so the panel keeps its
      // place under the cursor instead of jumping to the cursor's position.
      seeded = true
      dragging = true
      startMouse = now
      startOrigin = window.frame.origin
      onDragTrace?(
        "drag: seeded without mouseDown mouse=(\(Int(now.x)),\(Int(now.y))) origin=(\(Int(startOrigin.x)),\(Int(startOrigin.y)))"
      )
      return
    }
    let dx = now.x - startMouse.x
    let dy = now.y - startMouse.y
    if !dragging && hypot(dx, dy) < Self.dragSlop { return }
    dragging = true
    let proposed = NSPoint(x: startOrigin.x + dx, y: startOrigin.y + dy)
    let applied = onMagnetized?(proposed) ?? proposed
    window.setFrameOrigin(applied)
    onDragTrace?(
      "drag: mouse=(\(Int(now.x)),\(Int(now.y))) proposed=(\(Int(proposed.x)),\(Int(proposed.y))) applied=(\(Int(applied.x)),\(Int(applied.y)))\(applied == proposed ? "" : " SNAP")"
    )
    onMoved?()
  }

  override func mouseUp(with event: NSEvent) {
    seeded = false
    if dragging {
      dragging = false
      onDragTrace?(
        "drag: up origin=(\(Int(window?.frame.origin.x ?? 0)),\(Int(window?.frame.origin.y ?? 0)))"
      )
      onDragged?()
    } else {
      onClickModifiers?(event.modifierFlags)
      onClickAt?(convert(event.locationInWindow, from: nil))
      onClick?()
    }
  }

  var isDragging: Bool { dragging }
}
