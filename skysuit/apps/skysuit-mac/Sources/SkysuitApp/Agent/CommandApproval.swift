import AppKit
import Foundation

/// THE APPROVAL CARD: when the agent's provider-CLI driver (claude · codex) asks to
/// run a tool call outside its allowlist — a shell/python command above all — the host mirrors the
/// pending card to `<data>/approvals.json`; this pane draws it and answers it.
///
///   Allow once    → accept this one call; the next shell command pops the card again
///   Allow always  → accept AND switch this agent's shell switch ON (`<data>/agents.json` → the
///                   active record's `shellAccess = true`), so the agent keeps the shell freely —
///                   no more cards (the host reads the switch and runs the claude CLI with
///                   permissions bypassed)
///   Deny          → the call is refused; the agent is told the user declined
///
/// The host (hostd) hands the answer to the driver's approve() and clears the answer file.
/// An unanswered card is denied after 5 minutes (the driver's own CLAUDE_APPROVAL_TIMEOUT_MS).
struct ApprovalCard: Codable, Equatable {
  var id: String
  var kind: String?
  var command: String?
  var reason: String?
  var cwd: String?
  var details: String?
  var always: String?
}

struct ApprovalFeed: Codable {
  var at: String?
  var approvals: [ApprovalCard]
}

struct ApprovalAnswer: Codable {
  var id: String
  var accept: Bool
  var at: String
}

enum CommandApprovalFiles {
  static let feedName = "approvals.json"
  static let answerName = "approval-answer.json"

  static func feedPath(in dir: URL) -> URL { dir.appendingPathComponent(feedName, isDirectory: false) }
  static func answerPath(in dir: URL) -> URL { dir.appendingPathComponent(answerName, isDirectory: false) }

  /// The pending cards the host mirrored (missing / unreadable = none pending).
  static func readFeed(in dir: URL) -> [ApprovalCard] {
    guard let data = try? Data(contentsOf: feedPath(in: dir)),
      let feed = try? JSONDecoder().decode(ApprovalFeed.self, from: data)
    else { return [] }
    return feed.approvals
  }

  /// Write the user's answer atomically — the host's poll picks it up and removes the file.
  @discardableResult
  static func writeAnswer(_ answer: ApprovalAnswer, in dir: URL) -> Bool {
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    guard let data = try? encoder.encode(answer) else { return false }
    return (try? data.write(to: answerPath(in: dir), options: .atomic)) != nil
  }
}

enum CommandApprovalText {
  /// The shell command the card leads with. A claude Bash approval carries the tool name in
  /// `command` ("Bash") and the input in `details` (`{"command":"python x.py"}`); a codex approval
  /// carries the command itself in `command`. Nil when the card names neither.
  static func shellCommand(_ card: ApprovalCard) -> String? {
    if let details = card.details, let data = details.data(using: .utf8),
      let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
      let command = obj["command"] as? String,
      !command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    {
      return command
    }
    if let command = card.command?.trimmingCharacters(in: .whitespacesAndNewlines), !command.isEmpty,
      command != "Bash"
    {
      return command
    }
    return nil
  }

  /// The one-line heading the card shows: the command when there is one, else the tool name.
  static func headline(_ card: ApprovalCard) -> String {
    if let command = shellCommand(card) { return command }
    let tool = (card.command ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    return tool.isEmpty ? "tool call" : tool
  }
}

/// Watches `<data>/approvals.json` and shows ONE card at a time; a click writes the answer.
final class CommandApprovalController {
  let root: URL
  private let log: (String) -> Void
  private var watcher: FSWatcher?
  private var panel: NSPanel?
  private var showed: String?
  /// Cards answered in this process — the host clears the mirror on its next poll; until then
  /// the same card must not pop back up.
  private(set) var answered: Set<String> = []

  init(root: URL, log: @escaping (String) -> Void = { _ in }) {
    self.root = root
    self.log = log
  }

  var dir: URL { SkysuitPaths.dataDir(root: root) }

  func startWatching() {
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    watcher = FSWatcher(paths: [dir.path]) { [weak self] in
      DispatchQueue.main.async { self?.reload() }
    }
    reload()
  }

  func stopWatching() {
    watcher?.stop()
    watcher = nil
  }

  /// The first card still pending (not yet answered in this process), in the host's order.
  func pendingCards() -> [ApprovalCard] {
    CommandApprovalFiles.readFeed(in: dir).filter { !answered.contains($0.id) }
  }

  func reload() {
    let cards = pendingCards()
    guard let card = cards.first else {
      hide()
      return
    }
    if showed != card.id { show(card) }
  }

  /// Apply the user's choice: write the answer the host consumes, and for "Allow always" flip the
  /// active agent's shell switch first (the host re-reads `agents.json` as it auto-approves the
  /// rest of the live turn).
  func answer(_ card: ApprovalCard, accept: Bool, always: Bool) {
    if accept && always { _ = CommandApprovalController.setShellAccess(true, in: dir) }
    let answer = ApprovalAnswer(id: card.id, accept: accept, at: TranscriptFeed.isoStamp())
    let wrote = CommandApprovalFiles.writeAnswer(answer, in: dir)
    answered.insert(card.id)
    hide()
    let verdict = accept ? (always ? "allowed always — shell switch on" : "allowed once") : "denied"
    log("approval: \(card.id) — \(verdict)\(wrote ? "" : " (could not write \(CommandApprovalFiles.answerName))")")
    reload()
  }

  /// Flip the ACTIVE agent's shell switch in `<data>/agents.json` (the host reads it).
  @discardableResult
  static func setShellAccess(_ on: Bool, in dir: URL) -> Bool {
    var roster = AgentRosterStore.read(in: dir)
    guard let id = roster.activeId else { return false }
    guard roster.setShellAccess(on, for: id) else { return false }
    return AgentRosterStore.write(roster, in: dir)
  }

  // MARK: — the card pane

  private func show(_ card: ApprovalCard) {
    showed = card.id
    let panel = self.panel ?? buildPanel()
    self.panel = panel
    guard let material = panel.contentView else { return }
    material.subviews.forEach { $0.removeFromSuperview() }

    let command = CommandApprovalText.headline(card)
    let title = NSTextField(labelWithString: "Agent wants to run a command on this Mac")
    title.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
    title.textColor = .labelColor
    title.lineBreakMode = .byWordWrapping
    title.maximumNumberOfLines = 2

    let commandLabel = NSTextField(wrappingLabelWithString: command)
    commandLabel.font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
    commandLabel.textColor = .labelColor
    commandLabel.isSelectable = true
    commandLabel.maximumNumberOfLines = 8
    commandLabel.lineBreakMode = .byTruncatingTail

    var subviews: [NSView] = [title, commandLabel]
    if let reason = card.reason?.trimmingCharacters(in: .whitespacesAndNewlines), !reason.isEmpty {
      let note = NSTextField(wrappingLabelWithString: reason)
      note.font = NSFont.systemFont(ofSize: 11, weight: .regular)
      note.textColor = .secondaryLabelColor
      note.maximumNumberOfLines = 3
      subviews.append(note)
    }

    let once = ClosureButton.make("Allow once") { [weak self] in self?.answer(card, accept: true, always: false) }
    once.keyEquivalent = "\r"
    let alwaysButton = ClosureButton.make("Allow always") { [weak self] in self?.answer(card, accept: true, always: true) }
    // The note sits UNDER the button — "Allow always" is permanent and covers every
    // command from then on (shell or otherwise), not just this one.
    let alwaysNote = NSTextField(wrappingLabelWithString: "From now on: every command — shell or otherwise — runs without asking. Permanent.")
    alwaysNote.font = NSFont.systemFont(ofSize: 10, weight: .regular)
    alwaysNote.textColor = .secondaryLabelColor
    alwaysNote.maximumNumberOfLines = 3
    alwaysNote.preferredMaxLayoutWidth = 180
    let alwaysStack = NSStackView(views: [alwaysButton, alwaysNote])
    alwaysStack.orientation = .vertical
    alwaysStack.alignment = .centerX
    alwaysStack.spacing = 3
    let deny = ClosureButton.make("Deny") { [weak self] in self?.answer(card, accept: false, always: false) }
    let buttons = NSStackView(views: [deny, alwaysStack, once])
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
      commandLabel.widthAnchor.constraint(lessThanOrEqualToConstant: Self.width - 32),
      alwaysNote.widthAnchor.constraint(lessThanOrEqualToConstant: 190),
    ])

    // height follows the content: title + command + optional note + button row
    let fitting = stack.fittingSize
    let height = max(140, fitting.height)
    let screen = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame
    let bounds = screen ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
    let frame = NSRect(
      x: bounds.midX - Self.width / 2,
      y: bounds.maxY - height - 120,
      width: Self.width,
      height: height)
    panel.setFrame(frame, display: true)
    panel.makeKeyAndOrderFront(nil)
    log("approval: card up — \(command.prefix(80))")
  }

  private func hide() {
    guard showed != nil else { return }
    showed = nil
    panel?.orderOut(nil)
  }

  private static let width: CGFloat = 460

  /// internal so AssistWindowTests can read the panel level.
  func buildPanel() -> NSPanel {
    let panel = NSPanel(
      contentRect: NSRect(x: 0, y: 0, width: Self.width, height: 160),
      styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.hasShadow = true
    // Same z-order cure as the assist approval card: one step above the
    // live-caption floater, which calls orderFrontRegardless() at `.floating` on every
    // transcript update and would otherwise cover this card's title.
    panel.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1)
    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
    panel.isReleasedWhenClosed = false
    panel.hidesOnDeactivate = false

    let material = NSVisualEffectView(frame: NSRect(x: 0, y: 0, width: Self.width, height: 160))
    material.material = .hudWindow
    material.blendingMode = .behindWindow
    material.state = .active
    material.wantsLayer = true
    material.layer?.cornerRadius = 12
    material.layer?.masksToBounds = true
    panel.contentView = material
    return panel
  }
}
