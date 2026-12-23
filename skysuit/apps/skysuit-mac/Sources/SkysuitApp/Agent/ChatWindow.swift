import AppKit

enum ChatDevice {
  static func localHostname() -> String {
    var buf = [CChar](repeating: 0, count: 256)
    if gethostname(&buf, buf.count) == 0 { return String(cString: buf) }
    return "localhost"
  }

  static func hostDevice(host: String? = nil) -> TranscriptDevice {
    let raw = host ?? localHostname()
    let short = raw.split(separator: ".").first.map(String.init) ?? raw
    return TranscriptDevice(id: "mac-\(short)", name: "Mac chat", role: "host", platform: "macOS")
  }
}

enum ChatHistory {
  static func isDayFile(_ name: String) -> Bool {
    guard name.count == 16, name.hasSuffix(".jsonl") else { return false }
    let day = name.dropLast(6)
    let parts = day.split(separator: "-")
    return parts.count == 3 && parts.map(\.count) == [4, 2, 2]
      && parts.joined().allSatisfy(\.isNumber)
  }

  static func dayFiles(dir: URL) -> [String] {
    let names = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
    return names.filter(isDayFile).sorted().map { String($0.dropLast(6)) }
  }

  static func load(dir: URL, now: Date = Date()) -> [TranscriptEntry] {
    var raw: [TranscriptEntry] = []
    for day in dayFiles(dir: dir) {
      raw.append(contentsOf: TranscriptFeed.readDay(dir: dir, day: day))
    }
    raw.append(contentsOf: (try? TranscriptFeed.read(dir: dir)) ?? [])
    raw.append(contentsOf: AgentChatFeed.read(dir: dir))
    var seen = Set<String>()
    var rows: [TranscriptEntry] = []
    for e in raw where e.interim != true {
      let key = "\(e.at)|\(e.sourceId)|\(e.text)"
      if seen.insert(key).inserted { rows.append(e) }
    }
    rows.sort {
      if $0.startedAt != $1.startedAt { return $0.startedAt < $1.startedAt }
      return $0.at < $1.at
    }
    return rows
  }

  static func displayName(_ entry: TranscriptEntry, hostId: String) -> String {
    if TranscriptFeed.isAgent(entry) {
      return entry.speaker?.isEmpty == false ? entry.speaker! : AgentIdentity.defaultName
    }
    if TranscriptFeed.isEcho(entry) { return "echo · \(TranscriptFeed.speakerLabel(entry))" }
    if TranscriptFeed.isMic(entry) { return "You" }
    if TranscriptFeed.isDevice(entry) {
      if let d = entry.device, !d.id.isEmpty, d.id != hostId {
        return "You · \(d.name ?? d.id)"
      }
      return "You"
    }
    return TranscriptFeed.rowLabel(entry)
  }

  private static let clockFormatter: DateFormatter = {
    let f = DateFormatter()
    f.dateFormat = "HH:mm"
    return f
  }()

  static func clock(_ entry: TranscriptEntry, calendar: Calendar = .current) -> String {
    let iso = entry.startedAt.isEmpty ? entry.at : entry.startedAt
    guard let date = TranscriptFeed.instant(iso) else { return "" }
    return clockFormatter.string(from: date)
  }

  struct Row {
    let entry: TranscriptEntry
    let name: String
    let time: String
    let text: String
    let isAgent: Bool
    let isEcho: Bool
    let isEvent: Bool
  }

  static func rows(_ entries: [TranscriptEntry], hostId: String) -> [Row] {
    entries.map { e in
      let kind = TranscriptFeed.eventKind(e)
      return Row(
        entry: e,
        name: displayName(e, hostId: hostId),
        time: clock(e),
        text: kind.map { "*\($0)*" } ?? e.text,
        isAgent: TranscriptFeed.isAgent(e),
        isEcho: TranscriptFeed.isEcho(e),
        isEvent: kind != nil
      )
    }
  }
}

enum ChatOutbox {
  static let liveRingLimit = 48

  @discardableResult
  static func appendUtterance(
    dir: URL,
    text: String,
    device: TranscriptDevice = ChatDevice.hostDevice(),
    now: Date = Date()
  ) -> TranscriptEntry? {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return nil }
    let iso = TranscriptFeed.isoStamp(now)
    // A TYPED LINE IS ADDRESSED TO THE AGENT BY ITS AUTHOR: the in-app
    // agent host (hostd) acts only on ring entries marked `act` — the audio addresser
    // marks a spoken utterance when it names the suit, and a typed chat line has no
    // other marker, so it was shown and never turned. Mark it here, the same shape
    // the name addresser writes, so the chat is a path to the agent like speech is.
    let mark = TranscriptMark(act: true, by: "chat", reason: "typed in the chat window", at: iso)
    let entry = TranscriptEntry(
      at: iso, sourceId: device.id, sourceKind: "device",
      device: device, startedAt: iso, endedAt: iso,
      speaker: nil, speakers: nil, text: trimmed, mark: mark
    )
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let enc = JSONEncoder()

    let dayFile = dir.appendingPathComponent("\(TranscriptFeed.localDay(now)).jsonl")
    if let data = try? enc.encode(entry) {
      var line = data
      line.append(0x0A)
      if FileManager.default.fileExists(atPath: dayFile.path),
        let fh = try? FileHandle(forWritingTo: dayFile)
      {
        defer { try? fh.close() }
        _ = try? fh.seekToEnd()
        try? fh.write(contentsOf: line)
      } else {
        try? line.write(to: dayFile, options: .atomic)
      }
    }

    var entries = (try? TranscriptFeed.read(dir: dir)) ?? []
    entries.append(entry)
    if entries.count > liveRingLimit { entries.removeFirst(entries.count - liveRingLimit) }
    let feed = LiveTranscriptFeed(at: iso, entries: entries)
    if let data = try? enc.encode(feed) {
      try? data.write(to: TranscriptFeed.path(in: dir), options: .atomic)
    }
    return entry
  }
}

final class ChatRowCellView: NSView {
  static let nameFont = NSFont.systemFont(ofSize: 12, weight: .semibold)
  static let timeFont = NSFont.systemFont(ofSize: 11, weight: .regular)
  static let bodyFont = NSFont.systemFont(ofSize: 13, weight: .regular)
  static let sidePad: CGFloat = 14
  static let topPad: CGFloat = 4
  static let bottomPad: CGFloat = 6
  static let headerHeight: CGFloat = 16

  private let nameField = NSTextField(labelWithString: "")
  private let timeField = NSTextField(labelWithString: "")
  private let bodyField = NSTextField(wrappingLabelWithString: "")

  override var isFlipped: Bool { true }

  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    nameField.font = ChatRowCellView.nameFont
    nameField.lineBreakMode = .byTruncatingTail
    timeField.font = ChatRowCellView.timeFont
    timeField.textColor = .secondaryLabelColor
    bodyField.font = ChatRowCellView.bodyFont
    bodyField.textColor = .labelColor
    bodyField.isSelectable = true
    bodyField.maximumNumberOfLines = 0
    bodyField.lineBreakMode = .byWordWrapping
    addSubview(nameField)
    addSubview(timeField)
    addSubview(bodyField)
  }

  required init?(coder: NSCoder) { fatalError("ChatRowCellView is code-only") }

  func apply(_ row: ChatHistory.Row) {
    nameField.stringValue = row.name
    nameField.textColor = row.isAgent ? .controlAccentColor : .labelColor
    timeField.stringValue = row.time
    bodyField.stringValue = row.text
    bodyField.textColor = row.isEcho || row.isEvent ? .secondaryLabelColor : .labelColor
  }

  override func layout() {
    super.layout()
    let pad = ChatRowCellView.sidePad
    let w = max(0, bounds.width - pad * 2)
    let nameSize = (nameField.stringValue as NSString).size(withAttributes: [.font: ChatRowCellView.nameFont])
    let timeSize = (timeField.stringValue as NSString).size(withAttributes: [.font: ChatRowCellView.timeFont])
    let nameW = min(ceil(nameSize.width) + 8, max(0, w - ceil(timeSize.width) - 8))
    nameField.frame = NSRect(x: pad, y: ChatRowCellView.topPad, width: nameW, height: ChatRowCellView.headerHeight)
    timeField.frame = NSRect(
      x: pad + nameW + 8, y: ChatRowCellView.topPad + 1,
      width: ceil(timeSize.width), height: ChatRowCellView.headerHeight)
    let bodyTop = ChatRowCellView.topPad + ChatRowCellView.headerHeight + 2
    bodyField.frame = NSRect(
      x: pad, y: bodyTop, width: w,
      height: max(0, bounds.height - bodyTop - ChatRowCellView.bottomPad))
  }

  static func height(for row: ChatHistory.Row, width: CGFloat) -> CGFloat {
    let w = max(80, width - sidePad * 2)
    let rect = (row.text as NSString).boundingRect(
      with: NSSize(width: w, height: .greatestFiniteMagnitude),
      options: [.usesLineFragmentOrigin, .usesFontLeading],
      attributes: [.font: bodyFont])
    return ceil(rect.height) + topPad + headerHeight + 2 + bottomPad + 2
  }
}

final class ChatWindowController: NSObject, NSWindowDelegate, NSTableViewDataSource, NSTableViewDelegate {
  static let contentWidth: CGFloat = 620
  static let contentHeight: CGFloat = 720

  private let root: URL
  private let log: (String) -> Void
  private var window: NSWindow?
  private let scrollView = NSScrollView()
  private let tableView = NSTableView()
  private let composer = NSTextField()
  private let sendButton = NSButton(title: "Send", target: nil, action: nil)
  private let countLabel = NSTextField(labelWithString: "")
  private var rows: [ChatHistory.Row] = []
  private var watcher: FSWatcher?
  private let hostDevice = ChatDevice.hostDevice()
  /// The width the last row-height pass was measured at (so a later resize re-measures).
  private var heightsWidth: CGFloat = 0

  init(root: URL, log: @escaping (String) -> Void = { _ in }) {
    self.root = root
    self.log = log
    super.init()
  }

  deinit { watcher?.stop() }

  var isVisible: Bool { window?.isVisible ?? false }

  private var dir: URL { TranscriptController.transcriptDir(root: root) }

  private func buildWindow() {
    let w = NSWindow(
      contentRect: NSRect(
        x: 0, y: 0, width: ChatWindowController.contentWidth,
        height: ChatWindowController.contentHeight),
      styleMask: [.titled, .closable, .miniaturizable, .resizable],
      backing: .buffered, defer: false)
    w.title = "Skysuit — Chat"
    w.isReleasedWhenClosed = false
    w.delegate = self
    w.minSize = NSSize(width: 420, height: 420)
    w.center()

    let content = NSView()
    content.translatesAutoresizingMaskIntoConstraints = false
    w.contentView = content

    let heading = NSTextField(labelWithString: "Chat")
    heading.font = NSFont.systemFont(ofSize: 20, weight: .bold)
    heading.translatesAutoresizingMaskIntoConstraints = false

    countLabel.font = NSFont.systemFont(ofSize: 11)
    countLabel.textColor = .secondaryLabelColor
    countLabel.translatesAutoresizingMaskIntoConstraints = false

    let hint = NSTextField(labelWithString: "Type a message and press Return — the agent hears it like a spoken turn.")
    hint.font = NSFont.systemFont(ofSize: 11)
    hint.textColor = .secondaryLabelColor
    hint.translatesAutoresizingMaskIntoConstraints = false

    let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("chat"))
    column.resizingMask = .autoresizingMask
    tableView.addTableColumn(column)
    tableView.headerView = nil
    tableView.selectionHighlightStyle = .none
    tableView.intercellSpacing = NSSize(width: 0, height: 0)
    tableView.gridStyleMask = []
    tableView.backgroundColor = .clear
    tableView.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
    tableView.dataSource = self
    tableView.delegate = self
    tableView.usesAutomaticRowHeights = false
    tableView.frame = NSRect(x: 0, y: 0, width: ChatWindowController.contentWidth, height: 0)
    tableView.autoresizingMask = [.width]

    scrollView.documentView = tableView
    scrollView.hasVerticalScroller = true
    scrollView.autohidesScrollers = true
    scrollView.drawsBackground = false
    scrollView.borderType = .noBorder
    scrollView.translatesAutoresizingMaskIntoConstraints = false

    composer.placeholderString = "Write a message…"
    composer.font = NSFont.systemFont(ofSize: 14)
    composer.isEditable = true
    composer.isBordered = true
    composer.bezelStyle = .roundedBezel
    composer.usesSingleLineMode = true
    composer.target = self
    composer.action = #selector(sendTapped)
    composer.translatesAutoresizingMaskIntoConstraints = false

    sendButton.target = self
    sendButton.action = #selector(sendTapped)
    sendButton.bezelStyle = .rounded
    sendButton.translatesAutoresizingMaskIntoConstraints = false

    content.addSubview(heading)
    content.addSubview(countLabel)
    content.addSubview(scrollView)
    content.addSubview(hint)
    content.addSubview(composer)
    content.addSubview(sendButton)

    NSLayoutConstraint.activate([
      heading.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
      heading.topAnchor.constraint(equalTo: content.topAnchor, constant: 12),
      countLabel.leadingAnchor.constraint(equalTo: heading.trailingAnchor, constant: 10),
      countLabel.firstBaselineAnchor.constraint(equalTo: heading.firstBaselineAnchor),
      countLabel.trailingAnchor.constraint(lessThanOrEqualTo: content.trailingAnchor, constant: -16),

      scrollView.leadingAnchor.constraint(equalTo: content.leadingAnchor),
      scrollView.trailingAnchor.constraint(equalTo: content.trailingAnchor),
      scrollView.topAnchor.constraint(equalTo: heading.bottomAnchor, constant: 8),
      scrollView.bottomAnchor.constraint(equalTo: hint.topAnchor, constant: -6),

      hint.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
      hint.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -16),
      hint.bottomAnchor.constraint(equalTo: composer.topAnchor, constant: -6),

      composer.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
      composer.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -14),
      composer.heightAnchor.constraint(equalToConstant: 28),

      sendButton.leadingAnchor.constraint(equalTo: composer.trailingAnchor, constant: 8),
      sendButton.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -16),
      sendButton.centerYAnchor.constraint(equalTo: composer.centerYAnchor),
      sendButton.widthAnchor.constraint(equalToConstant: 68),
    ])

    window = w
  }

  func show() {
    let t0 = Date()
    if window == nil { buildWindow() }
    let t1 = Date()
    reload(scrollToEnd: true)
    let t2 = Date()
    startWatching()
    NSApp.activate(ignoringOtherApps: true)
    window?.makeKeyAndOrderFront(nil)
    window?.makeFirstResponder(composer)
    let total = Int(Date().timeIntervalSince(t0) * 1000)
    let build = Int(t1.timeIntervalSince(t0) * 1000)
    let reloadMs = Int(t2.timeIntervalSince(t1) * 1000)
    log("chat: showing the chat window (\(rows.count) message(s) of history) — build \(build) ms · reload \(reloadMs) ms · total \(total) ms")
  }

  private func startWatching() {
    guard watcher == nil else { return }
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    watcher = FSWatcher(paths: [dir.path], ignoreSelf: false) { [weak self] in
      DispatchQueue.main.async { self?.reload(scrollToEnd: false) }
    }
  }

  private func stopWatching() {
    watcher?.stop()
    watcher = nil
  }

  /// The width the chat cells are actually laid out at. `show()` reloads BEFORE the window
  /// has had a layout pass: the scroll view's content width is still 0 and the table view
  /// still carries the table column's default width (132 pt), so heightOfRow: was asked at
  /// 132 → every row wrapped for a ~104 pt column and came out 5–10× too tall (the text at
  /// the top of a mostly blank cell; the bottom of the scroll showed only the last line —
  /// ). Measure at the window's designed content width until the scroll view
  /// has a real one.
  private var rowWidth: CGFloat {
    let w = scrollView.contentSize.width
    return w > 100 ? w : ChatWindowController.contentWidth
  }

  private func reload(scrollToEnd: Bool) {
    let t0 = Date()
    let wasAtBottom = isAtBottom()
    let loaded = ChatHistory.load(dir: dir)
    rows = ChatHistory.rows(loaded, hostId: hostDevice.id)
    countLabel.stringValue = "\(rows.count) message\(rows.count == 1 ? "" : "s")"
    let width = rowWidth
    if abs(tableView.frame.width - width) > 1 {
      tableView.setFrameSize(NSSize(width: width, height: tableView.frame.height))
    }
    heightsWidth = width
    tableView.reloadData()
    if scrollToEnd || wasAtBottom { scrollToBottom() }
    let ms = Int(Date().timeIntervalSince(t0) * 1000)
    if ms > 50 { log("chat: reloaded \(rows.count) message(s) in \(ms) ms") }
  }

  private func isAtBottom() -> Bool {
    guard let doc = scrollView.documentView else { return true }
    let visible = scrollView.contentView.bounds
    return visible.maxY >= doc.bounds.height - 60
  }

  private func scrollToBottom() {
    guard !rows.isEmpty else { return }
    DispatchQueue.main.async { [weak self] in
      guard let self else { return }
      self.tableView.scrollRowToVisible(self.rows.count - 1)
    }
  }

  @objc private func sendTapped() {
    let text = composer.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !text.isEmpty else { return }
    let entry = ChatOutbox.appendUtterance(dir: dir, text: text)
    composer.stringValue = ""
    if entry != nil {
      log("chat: sent a typed message — \(text.prefix(80))")
    }
    reload(scrollToEnd: true)
  }

  func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

  func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
    ChatRowCellView.height(for: rows[row], width: rowWidth)
  }

  func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
    let id = NSUserInterfaceItemIdentifier("ChatRow")
    let cell: ChatRowCellView
    if let reused = tableView.makeView(withIdentifier: id, owner: self) as? ChatRowCellView {
      cell = reused
    } else {
      cell = ChatRowCellView()
      cell.identifier = id
    }
    cell.apply(rows[row])
    return cell
  }

  func windowWillClose(_ notification: Notification) {
    stopWatching()
  }

  func windowDidResize(_ notification: Notification) {
    guard let content = window?.contentView else { return }
    let width = content.bounds.width
    if width > 100, abs(tableView.frame.width - width) > 1 {
      tableView.setFrameSize(NSSize(width: width, height: tableView.frame.height))
    }
    // the table view's frame width follows the clip view on its own (autoresizingMask
    // .width), so comparing the two frames said "unchanged" while the heights were still
    // measured at the old width — compare against the width the heights came from instead.
    let measure = rowWidth
    if abs(heightsWidth - measure) > 1 {
      heightsWidth = measure
      tableView.reloadData()
    }
  }
}

enum ChatCLI {
  static func run(_ args: [String]) -> Int32? {
    guard args.contains("--chat-history") else { return nil }
    let root = SkysuitPaths.root()
    let dir = TranscriptController.transcriptDir(root: root)
    let rows = ChatHistory.load(dir: dir)
    if rows.isEmpty {
      print("chat: empty — no transcript under \(dir.path)")
      return 0
    }
    for entry in rows { print(TranscriptFeed.line(entry)) }
    return 0
  }
}
