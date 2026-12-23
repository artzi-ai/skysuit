import AppKit
import Foundation

/// THE ASSIST WINDOWS:
///
///   AssistWindowController — the wearer's side of the ceremony:
///     · OPEN   "An agent is ready to assist you" + the 6-char code to read aloud
///     · LINKED the LIVE ASSIST SESSION indicator: who/what is happening right now
///              + the Stop · End session control (dies with the session)
///
///   AssistCardController — the approval card for ONE action the assister asked for:
///     Allow once · Allow for this session (per category, with the categorical WARNING)
///     · Deny. Same card shape as the command approval card (CommandApprovalController).
final class AssistWindowController {
  private let log: (String) -> Void
  private var panel: NSPanel?
  private var mode: String = ""
  var onStop: (() -> Void)?

  init(log: @escaping (String) -> Void = { _ in }) { self.log = log }

  private static let width: CGFloat = 460

  func showCode(code: String, machine: String, expiresAt: String?) {
    mode = "code"
    let panel = build()
    guard let material = panel.contentView else { return }
    material.subviews.forEach { $0.removeFromSuperview() }

    let title = NSTextField(labelWithString: "An agent is ready to assist you")
    title.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
    title.textColor = .labelColor

    let machineLine = NSTextField(wrappingLabelWithString: "On this Mac: \(machine)")
    machineLine.font = NSFont.systemFont(ofSize: 11, weight: .regular)
    machineLine.textColor = .secondaryLabelColor

    let codeLabel = NSTextField(labelWithString: code)
    codeLabel.font = NSFont.monospacedSystemFont(ofSize: 30, weight: .bold)
    codeLabel.textColor = .labelColor
    codeLabel.isSelectable = true
    codeLabel.alignment = .center

    let caption = NSTextField(
      wrappingLabelWithString:
        "Read this code to the person assisting you. It works once, for this request only, and expires in 15 minutes."
    )
    caption.font = NSFont.systemFont(ofSize: 11, weight: .regular)
    caption.textColor = .secondaryLabelColor
    caption.maximumNumberOfLines = 3

    let cancel = ClosureButton.make("Cancel request") { [weak self] in self?.onStop?() }
    let buttons = NSStackView(views: [cancel])
    buttons.orientation = .horizontal
    buttons.alignment = .centerY

    let stack = NSStackView(views: [title, machineLine, codeLabel, caption, buttons])
    stack.translatesAutoresizingMaskIntoConstraints = false
    stack.orientation = .vertical
    stack.alignment = .centerX
    stack.spacing = 8
    stack.setCustomSpacing(12, after: machineLine)
    stack.setCustomSpacing(12, after: codeLabel)
    material.addSubview(stack)
    NSLayoutConstraint.activate([
      stack.leadingAnchor.constraint(equalTo: material.leadingAnchor, constant: 18),
      stack.trailingAnchor.constraint(equalTo: material.trailingAnchor, constant: -18),
      stack.topAnchor.constraint(equalTo: material.topAnchor, constant: 16),
      stack.bottomAnchor.constraint(equalTo: material.bottomAnchor, constant: -16),
      caption.widthAnchor.constraint(lessThanOrEqualToConstant: Self.width - 36),
    ])
    place(panel, height: max(170, stack.fittingSize.height))
    log("assist: code window up")
  }

  func showLinked(
    id: String, machine: String, assister: String? = nil, action: String?,
    sessionCategories: [String]
  ) {
    mode = "linked"
    let panel = build()
    guard let material = panel.contentView else { return }
    material.subviews.forEach { $0.removeFromSuperview() }

    let title = NSTextField(labelWithString: "Assist session active")
    title.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
    title.textColor = .labelColor

    let idLine = NSTextField(
      wrappingLabelWithString: AssistText.connectedLine(assister: assister, machine: machine, id: id))
    idLine.font = NSFont.systemFont(ofSize: 11, weight: .regular)
    idLine.textColor = .secondaryLabelColor

    let nowLine = NSTextField(
      wrappingLabelWithString: action.map { "Now: \($0)" } ?? "Waiting for the next request…")
    nowLine.font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
    nowLine.textColor = .labelColor
    nowLine.maximumNumberOfLines = 3
    nowLine.lineBreakMode = .byTruncatingTail

    var views: [NSView] = [title, idLine, nowLine]
    if !sessionCategories.isEmpty {
      let allowed = NSTextField(
        wrappingLabelWithString: "Allowed for this session: \(sessionCategories.joined(separator: " · "))")
      allowed.font = NSFont.systemFont(ofSize: 10, weight: .regular)
      allowed.textColor = .secondaryLabelColor
      allowed.maximumNumberOfLines = 2
      views.append(allowed)
    }

    let stop = ClosureButton.make("Stop · End session") { [weak self] in self?.onStop?() }
    let buttons = NSStackView(views: [stop])
    buttons.orientation = .horizontal
    buttons.alignment = .centerY
    views.append(buttons)

    let stack = NSStackView(views: views)
    stack.translatesAutoresizingMaskIntoConstraints = false
    stack.orientation = .vertical
    stack.alignment = .leading
    stack.spacing = 8
    material.addSubview(stack)
    NSLayoutConstraint.activate([
      stack.leadingAnchor.constraint(equalTo: material.leadingAnchor, constant: 16),
      stack.trailingAnchor.constraint(equalTo: material.trailingAnchor, constant: -16),
      stack.topAnchor.constraint(equalTo: material.topAnchor, constant: 14),
      stack.bottomAnchor.constraint(equalTo: material.bottomAnchor, constant: -14),
      nowLine.widthAnchor.constraint(lessThanOrEqualToConstant: Self.width - 32),
      idLine.widthAnchor.constraint(lessThanOrEqualToConstant: Self.width - 32),
    ])
    place(panel, height: max(140, stack.fittingSize.height))
  }

  func hide() {
    guard mode != "" else { return }
    mode = ""
    panel?.orderOut(nil)
  }

  private func place(_ panel: NSPanel, height: CGFloat) {
    let screen = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame
    let bounds = screen ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
    let frame = NSRect(
      x: bounds.midX - Self.width / 2,
      y: bounds.maxY - height - 120,
      width: Self.width,
      height: height)
    panel.setFrame(frame, display: true)
    panel.makeKeyAndOrderFront(nil)
  }

  private func build() -> NSPanel {
    if let panel { return panel }
    let panel = NSPanel(
      contentRect: NSRect(x: 0, y: 0, width: Self.width, height: 170),
      styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.hasShadow = true
    panel.level = .floating
    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
    panel.isReleasedWhenClosed = false
    panel.hidesOnDeactivate = false

    let material = NSVisualEffectView(frame: NSRect(x: 0, y: 0, width: Self.width, height: 170))
    material.material = .hudWindow
    material.blendingMode = .behindWindow
    material.state = .active
    material.wantsLayer = true
    material.layer?.cornerRadius = 12
    material.layer?.masksToBounds = true
    panel.contentView = material
    self.panel = panel
    return panel
  }
}

/// THE ASSIST APPROVAL CARD: one action the assister asked for.
///   Allow once               → this one action runs
///   Allow for this session   → this CATEGORY runs without asking for the rest of the
///                              session (the categorical WARNING sits under the button)
///   Deny                     → refused, reported back as the action's result
final class AssistCardController {
  private let log: (String) -> Void
  private var panel: NSPanel?
  private var current: AssistAction?
  var onDecision: ((AssistAction, String) -> Void)?

  init(log: @escaping (String) -> Void = { _ in }) { self.log = log }

  private static let width: CGFloat = 480

  func show(_ action: AssistAction) {
    current = action
    let panel = build()
    guard let material = panel.contentView else { return }
    material.subviews.forEach { $0.removeFromSuperview() }

    let title = NSTextField(labelWithString: "An agent wants to \(AssistText.categoryLabel(action.category)) on this Mac")
    title.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
    title.textColor = .labelColor
    title.lineBreakMode = .byWordWrapping
    title.maximumNumberOfLines = 2

    var subviews: [NSView] = [title]
    if let line = AssistText.askLine(action) {
      let command = NSTextField(wrappingLabelWithString: line)
      command.font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
      command.textColor = .labelColor
      command.isSelectable = true
      command.maximumNumberOfLines = 6
      command.lineBreakMode = .byTruncatingTail
      subviews.append(command)
    }
    let idLine = NSTextField(labelWithString: "assist action \(action.id)")
    idLine.font = NSFont.systemFont(ofSize: 10, weight: .regular)
    idLine.textColor = .tertiaryLabelColor
    subviews.append(idLine)

    let once = ClosureButton.make("Allow once") { [weak self] in self?.decide("once") }
    once.keyEquivalent = "\r"
    let session = ClosureButton.make("Allow for this session") { [weak self] in self?.decide("session") }
    let warning = NSTextField(wrappingLabelWithString: AssistText.sessionWarning(action.category))
    warning.font = NSFont.systemFont(ofSize: 10, weight: .regular)
    warning.textColor = .secondaryLabelColor
    warning.maximumNumberOfLines = 4
    warning.preferredMaxLayoutWidth = 210
    let sessionStack = NSStackView(views: [session, warning])
    sessionStack.orientation = .vertical
    sessionStack.alignment = .centerX
    sessionStack.spacing = 3
    let deny = ClosureButton.make("Deny") { [weak self] in self?.decide("deny") }
    let buttons = NSStackView(views: [deny, sessionStack, once])
    buttons.orientation = .horizontal
    buttons.alignment = .top
    buttons.spacing = 8

    let stack = NSStackView(views: subviews + [buttons])
    stack.translatesAutoresizingMaskIntoConstraints = false
    stack.orientation = .vertical
    stack.alignment = .leading
    stack.spacing = 8
    material.addSubview(stack)
    NSLayoutConstraint.activate([
      stack.leadingAnchor.constraint(equalTo: material.leadingAnchor, constant: 16),
      stack.trailingAnchor.constraint(equalTo: material.trailingAnchor, constant: -16),
      stack.topAnchor.constraint(equalTo: material.topAnchor, constant: 14),
      stack.bottomAnchor.constraint(equalTo: material.bottomAnchor, constant: -14),
      warning.widthAnchor.constraint(lessThanOrEqualToConstant: 220),
    ])

    let height = max(150, stack.fittingSize.height)
    let screen = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame
    let bounds = screen ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
    panel.setFrame(
      NSRect(x: bounds.midX - Self.width / 2, y: bounds.maxY - height - 120, width: Self.width, height: height),
      display: true)
    panel.makeKeyAndOrderFront(nil)
    log("assist: card up — \(action.category) \(action.id)")
  }

  private func decide(_ decision: String) {
    guard let action = current else { return }
    current = nil
    hide()
    onDecision?(action, decision)
  }

  func hide() {
    current = nil
    panel?.orderOut(nil)
  }

  /// internal so AssistWindowTests can read the panel level.
  func build() -> NSPanel {
    if let panel { return panel }
    let panel = NSPanel(
      contentRect: NSRect(x: 0, y: 0, width: Self.width, height: 170),
      styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.hasShadow = true
    // One step ABOVE the live-caption floater: LiveCaptionPanel calls
    // orderFrontRegardless() at `.floating` on every transcript update, and among equal
    // levels the last call wins — so at `.floating` the caption bubble covered this card's
    // title. The card gates an assist action and must stay on top.
    panel.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1)
    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
    panel.isReleasedWhenClosed = false
    panel.hidesOnDeactivate = false

    let material = NSVisualEffectView(frame: NSRect(x: 0, y: 0, width: Self.width, height: 170))
    material.material = .hudWindow
    material.blendingMode = .behindWindow
    material.state = .active
    material.wantsLayer = true
    material.layer?.cornerRadius = 12
    material.layer?.masksToBounds = true
    panel.contentView = material
    self.panel = panel
    return panel
  }
}
