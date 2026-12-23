import AppKit

final class AvatarTextPromptPanel: NSPanel {
  var onResignKey: (() -> Void)?
  override var canBecomeKey: Bool { true }
  override var canBecomeMain: Bool { false }
  override func resignKey() {
    super.resignKey()
    onResignKey?()
  }
}

final class AvatarTextPromptController: NSObject, NSTextFieldDelegate {
  static let width: CGFloat = 420
  static let height: CGFloat = 58
  static let gap: CGFloat = 10
  static let edgeInset: CGFloat = 8

  private let root: URL
  private let log: (String) -> Void
  private var panel: AvatarTextPromptPanel?
  private let field = NSTextField()

  init(root: URL, log: @escaping (String) -> Void = { _ in }) {
    self.root = root
    self.log = log
    super.init()
  }

  var isVisible: Bool { panel?.isVisible ?? false }

  static func outgoingText(_ raw: String) -> String? {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    return trimmed.isEmpty ? nil : trimmed
  }

  static func frame(under faceFrame: NSRect?, screen: NSRect?) -> NSRect {
    let w = width, h = height
    let bounds = screen ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
    let minX = bounds.minX + edgeInset
    let maxX = bounds.maxX - edgeInset - w
    let minY = bounds.minY + edgeInset
    let maxY = bounds.maxY - edgeInset - h
    func clamp(_ v: CGFloat, _ lo: CGFloat, _ hi: CGFloat) -> CGFloat {
      if hi < lo { return lo }
      return min(max(v, lo), hi)
    }
    guard let face = faceFrame else {
      return NSRect(
        x: clamp(bounds.midX - w / 2, minX, maxX),
        y: clamp(bounds.maxY - h - 60, minY, maxY), width: w, height: h)
    }
    return NSRect(
      x: clamp(face.midX - w / 2, minX, maxX),
      y: clamp(face.minY - h - gap, minY, maxY), width: w, height: h)
  }

  private var dir: URL { TranscriptController.transcriptDir(root: root) }

  func show(under faceFrame: NSRect? = nil) {
    if panel == nil { build() }
    guard let panel else { return }
    let screen = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame
    panel.setFrame(Self.frame(under: faceFrame, screen: screen), display: true)
    field.stringValue = ""
    NSApp.activate(ignoringOtherApps: true)
    panel.makeKeyAndOrderFront(nil)
    panel.makeFirstResponder(field)
    log("avatar: text prompt open")
  }

  func close() {
    guard let panel, panel.isVisible else { return }
    panel.orderOut(nil)
  }

  private func build() {
    let panel = AvatarTextPromptPanel(
      contentRect: NSRect(x: 0, y: 0, width: Self.width, height: Self.height),
      styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.hasShadow = true
    panel.level = .floating
    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
    panel.isReleasedWhenClosed = false

    let material = NSVisualEffectView(
      frame: NSRect(x: 0, y: 0, width: Self.width, height: Self.height))
    material.material = .hudWindow
    material.blendingMode = .behindWindow
    material.state = .active
    material.wantsLayer = true
    material.layer?.cornerRadius = 12
    material.layer?.masksToBounds = true
    panel.contentView = material

    let hint = NSTextField(labelWithString: "Message to the agent · Return sends · Esc cancels")
    hint.font = NSFont.systemFont(ofSize: 11, weight: .regular)
    hint.textColor = .secondaryLabelColor
    hint.translatesAutoresizingMaskIntoConstraints = false

    field.placeholderString = "Type a message…"
    field.font = NSFont.systemFont(ofSize: 15, weight: .regular)
    field.isEditable = true
    field.isSelectable = true
    field.isBordered = false
    field.drawsBackground = false
    field.focusRingType = .none
    field.usesSingleLineMode = true
    field.delegate = self
    field.target = self
    field.action = #selector(submit)
    field.translatesAutoresizingMaskIntoConstraints = false

    material.addSubview(hint)
    material.addSubview(field)
    NSLayoutConstraint.activate([
      hint.leadingAnchor.constraint(equalTo: material.leadingAnchor, constant: 16),
      hint.trailingAnchor.constraint(lessThanOrEqualTo: material.trailingAnchor, constant: -16),
      hint.topAnchor.constraint(equalTo: material.topAnchor, constant: 10),
      field.leadingAnchor.constraint(equalTo: material.leadingAnchor, constant: 16),
      field.trailingAnchor.constraint(equalTo: material.trailingAnchor, constant: -16),
      field.topAnchor.constraint(equalTo: hint.bottomAnchor, constant: 2),
    ])

    panel.onResignKey = { [weak self] in self?.close() }
    self.panel = panel
  }

  @objc private func submit() {
    guard let text = Self.outgoingText(field.stringValue) else {
      close()
      return
    }
    let entry = ChatOutbox.appendUtterance(dir: dir, text: text)
    if entry != nil {
      log("avatar: sent a typed message — \(text.prefix(80))")
    }
    close()
  }

  func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
    if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
      close()
      log("avatar: text prompt closed")
      return true
    }
    return false
  }
}
