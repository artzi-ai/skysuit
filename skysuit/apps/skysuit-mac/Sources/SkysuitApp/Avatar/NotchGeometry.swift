import AppKit

struct NotchGeometry: Equatable {
  let rect: CGRect

  static let cornerRadius: CGFloat = 8
  static let cornerCover: CGFloat = 10

  static func screenRect(for screen: NSScreen?) -> CGRect? {
    guard let screen,
      let left = screen.auxiliaryTopLeftArea,
      let right = screen.auxiliaryTopRightArea
    else { return nil }
    let width = right.minX - left.maxX
    guard width > 40 else { return nil }
    let bottom = left.minY
    let top = screen.frame.maxY
    guard top - bottom > 4 else { return nil }
    return CGRect(x: left.maxX, y: bottom, width: width, height: top - bottom)
  }

  static func about(screen: NSScreen?, panelFrame: NSRect) -> NotchGeometry? {
    guard let r = screenRect(for: screen) else { return nil }
    return NotchGeometry(rect: r.offsetBy(dx: -panelFrame.minX, dy: -panelFrame.minY))
  }

  init(rect: CGRect) { self.rect = rect }

  static func synthetic(screenTop: CGFloat, notchBottom: CGFloat, notchWidth: CGFloat, centreX: CGFloat) -> NotchGeometry {
    NotchGeometry(rect: CGRect(x: centreX - notchWidth / 2, y: notchBottom, width: notchWidth, height: screenTop - notchBottom))
  }
}
