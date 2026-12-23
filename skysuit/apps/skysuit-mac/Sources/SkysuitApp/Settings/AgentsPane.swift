import AppKit
import Foundation

/// A checkbox with a closure handler — the pane's toggle for the per-agent shell switch.
private final class ClosureCheckbox: NSButton {
  var handler: (() -> Void)?

  static func make(_ title: String, _ handler: @escaping () -> Void) -> ClosureCheckbox {
    let b = ClosureCheckbox(checkboxWithTitle: title, target: nil, action: nil)
    b.handler = handler
    b.target = b
    b.action = #selector(fire)
    b.font = NSFont.systemFont(ofSize: 11, weight: .regular)
    b.translatesAutoresizingMaskIntoConstraints = false
    return b
  }

  @objc private func fire() { handler?() }
}

/// Settings → Agents: the roster on `<data>/agents.json`,
/// ONE active agent at a time, with Activate / Stop / Remove and the New Agent… entry that opens
/// the establishment wizard. Every click writes the store and reports the new roster through
/// `onRosterChanged`, so the app can switch the suit to the newly active agent.
final class AgentsPaneController: NSObject {
  private let root: URL
  private let log: (String) -> Void
  private var roster: AgentRoster
  private weak var rowsStack: NSStackView?
  private weak var statusLabel: NSTextField?

  /// New Agent… — the window opens the establishment wizard on the current roster.
  var onOpenWizard: ((AgentRoster) -> Void)?
  /// Edit… on a row: reopen the wizard prefilled from the record.
  var onEditAgent: ((AgentRoster, AgentRecord) -> Void)?
  /// Fired after a change was written to `<data>/agents.json`.
  var onRosterChanged: ((AgentRoster) -> Void)?

  init(root: URL, log: @escaping (String) -> Void = { _ in }) {
    self.root = root
    self.log = log
    self.roster = AgentRosterStore.read(in: SkysuitPaths.dataDir(root: root))
    super.init()
  }

  private var dataDir: URL { SkysuitPaths.dataDir(root: root) }

  func makeView() -> NSView {
    roster = AgentRosterStore.read(in: dataDir)

    let stack = NSStackView()
    stack.translatesAutoresizingMaskIntoConstraints = false
    stack.orientation = .vertical
    stack.alignment = .leading
    stack.spacing = 12

    stack.addArrangedSubview(settingsHeading("Agents"))
    let lead = settingsLead(
      "The agents this Mac has been given — one active at a time. A new agent is created, tested, then activated: Activate stays locked until the audio echo and one isolated request both pass.")
    stack.addArrangedSubview(lead)
    lead.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true

    let rows = NSStackView()
    rows.translatesAutoresizingMaskIntoConstraints = false
    rows.orientation = .vertical
    rows.alignment = .leading
    rows.spacing = 8
    rowsStack = rows
    stack.addArrangedSubview(rows)
    rows.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true

    let newButton = ClosureButton.make("New Agent…") { [weak self] in
      guard let self else { return }
      self.onOpenWizard?(self.roster)
    }
    stack.addArrangedSubview(newButton)

    let status = NSTextField(labelWithString: "Agents are stored in \(AgentRosterStore.path(in: dataDir).path)")
    status.font = NSFont.systemFont(ofSize: 11, weight: .regular)
    status.textColor = .secondaryLabelColor
    status.lineBreakMode = .byTruncatingMiddle
    statusLabel = status
    stack.addArrangedSubview(status)

    refresh()
    return stack
  }

  private func refresh() {
    guard let rowsStack else { return }
    rowsStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
    if roster.agents.isEmpty {
      rowsStack.addArrangedSubview(
        settingsSmall("No agent yet — create one to give the suit an agent."))
      return
    }
    for record in roster.agents {
      rowsStack.addArrangedSubview(row(for: record))
    }
  }

  private func row(for record: AgentRecord) -> NSView {
    let isActive = roster.activeId == record.id

    let name = NSTextField(labelWithString: record.name)
    name.font = NSFont.systemFont(ofSize: 14, weight: .semibold)
    name.textColor = .labelColor

    var header: [NSView] = [name]
    if isActive {
      let badge = NSTextField(labelWithString: "Active")
      badge.font = NSFont.systemFont(ofSize: 11, weight: .semibold)
      badge.textColor = .systemGreen
      header.append(badge)
    }
    let headerRow = NSStackView(views: header)
    headerRow.orientation = .horizontal
    headerRow.alignment = .centerY
    headerRow.spacing = 8

    let detail = settingsSmall(record.rosterDetail)

    // the per-agent shell switch: "Allow always" on the approval card turns it on —
    // on = the agent runs commands freely (no cards); off = every command asks on a card
    let shell = ClosureCheckbox.make("Shell commands allowed — no approval cards") { [weak self] in
      guard let self else { return }
      let on = self.roster.agent(record.id)?.shellEnabled != true
      self.apply("\(record.name) shell commands \(on ? "allowed — no more approval cards" : "ask on a card again")") {
        $0.setShellAccess(on, for: record.id)
      }
    }
    shell.state = record.shellEnabled ? .on : .off
    shell.toolTip =
      "On: the agent may run shell commands on this Mac freely, no approval cards. Off: every command pops an approval card (Allow once / Allow always / Deny)."

    let left = NSStackView(views: [headerRow, detail, shell])
    left.orientation = .vertical
    left.alignment = .leading
    left.spacing = 2

    var buttons: [NSView] = []
    // Edit… —
    // reopens the New Agent page prefilled from this record, so provider/model/skin can change
    // without Remove + recreate.
    buttons.append(
      ClosureButton.make("Edit…") { [weak self] in
        guard let self else { return }
        self.onEditAgent?(self.roster, record)
      })
    if !isActive {
      buttons.append(
        ClosureButton.make("Activate") { [weak self] in
          guard let self else { return }
          self.apply("activated \(record.name)") { $0.activate(record.id) }
        })
    } else {
      buttons.append(
        ClosureButton.make("Stop") { [weak self] in
          guard let self else { return }
          self.apply("stopped \(record.name)") { $0.stop() }
        })
    }
    buttons.append(
      ClosureButton.make("Remove") { [weak self] in
        guard let self else { return }
        self.apply("removed \(record.name)") { _ = $0.remove(record.id) }
      })

    let buttonRow = NSStackView(views: buttons)
    buttonRow.orientation = .horizontal
    buttonRow.alignment = .centerY
    buttonRow.spacing = 8

    let row = NSStackView(views: [left, buttonRow])
    row.translatesAutoresizingMaskIntoConstraints = false
    row.orientation = .horizontal
    row.alignment = .centerY
    row.spacing = 12
    row.distribution = .fill
    left.setContentHuggingPriority(.defaultLow, for: .horizontal)
    buttonRow.setContentHuggingPriority(.required, for: .horizontal)
    detail.widthAnchor.constraint(lessThanOrEqualToConstant: 380).isActive = true

    return settingsCard(row)
  }

  private func apply(_ message: String, _ mutate: (inout AgentRoster) -> Void) {
    var next = roster
    mutate(&next)
    roster = next
    AgentRosterStore.write(roster, in: dataDir)
    statusLabel?.stringValue = message
    log("agents: \(message)")
    onRosterChanged?(roster)
    refresh()
  }
}
