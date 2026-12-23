import AppKit
import Foundation

struct TimingsLegs: Codable {
  let catchMs: Double?
  let waitMs: Double?
  let replyMs: Double?
  let renderMs: Double?
  let totalMs: Double?
}

struct TimingsTurn: Codable {
  let key: String?
  let text: String?
  let at: String
  let endedAt: String?
  let bootAt: String?
  let sayAt: String?
  let voiceAt: String?
  let voiceMs: Double?
  let state: String?
  let legs: TimingsLegs?
}

struct TimingsAvg: Codable {
  let n: Int?
  let catchMs: Double?
  let waitMs: Double?
  let replyMs: Double?
  let renderMs: Double?
  let totalMs: Double?
}

struct TimingsCost: Codable {
  let at: String?
  let leftUsd: Double?
  let hourlyUsd: Double?
  let hourlyHours: Double?
  let last1hUsd: Double?
  let last3hUsd: Double?
  let last24hUsd: Double?
}

struct TimingsQueueItem: Codable {
  let at: String?
  let text: String?
  let id: String?
  let code: String?
  let priority: String?
  /// how many said utterances a collapsed QUEUE group stands for (host writer)
  let count: Int?
}

struct TimingsQueue: Codable {
  let at: String?
  let waiting: Int?
  let running: Int?
  let oldestAt: String?
  let oldestMs: Double?
  let items: [TimingsQueueItem]?
}

struct TimingsWorkingItem: Codable {
  let id: String?
  let code: String?
  let at: String?
  let text: String?
  let short: String?
  let priority: String?
  let fastlane: Bool?
  let detail: String?
}

struct TimingsWorking: Codable {
  let at: String?
  let count: Int?
  let allowed: Int?
  let items: [TimingsWorkingItem]?
}

/// The selectable SPARK windows: day · hour · minute · second.
enum TimingsSparkWindow: String, CaseIterable {
  case day, hour, minute, second

  /// the chip glyph + the unit suffix on every label (`$`/h, tokens/h …)
  var unit: String {
    switch self {
    case .day: return "d"
    case .hour: return "h"
    case .minute: return "m"
    case .second: return "s"
    }
  }

  var chipTitle: String { unit.uppercased() }

  /// the window's name in the hover floaty 
  var displayName: String {
    switch self {
    case .day: return "DAILY"
    case .hour: return "HOURLY"
    case .minute: return "MINUTE"
    case .second: return "SECOND"
    }
  }

  /// the bucket count a writer emits for the window when the feed states none
  var nominalBuckets: Int {
    switch self {
    case .day: return 14
    case .hour: return 24
    case .minute: return 60
    case .second: return 60
    }
  }
}

/// One SPARK window as the writers emit it: `buckets` buckets of `bucketMs`,
/// oldest first, the RUNNING bucket last (the top-level sparkline fields are
/// the hour window, kept for older readers).
struct TimingsSparkWindowData: Codable {
  let bucketMs: Double?
  let buckets: Int?
  let burnUsdPerHour: [Double?]?
  let tokensPerHour: [Double?]?

  var hasData: Bool {
    (burnUsdPerHour ?? []).contains { $0 != nil } || (tokensPerHour ?? []).contains { $0 != nil }
  }

  var count: Int { max(burnUsdPerHour?.count ?? 0, tokensPerHour?.count ?? 0) }
}

struct TimingsSparkWindows: Codable {
  let day: TimingsSparkWindowData?
  let hour: TimingsSparkWindowData?
  let minute: TimingsSparkWindowData?
  let second: TimingsSparkWindowData?

  subscript(_ w: TimingsSparkWindow) -> TimingsSparkWindowData? {
    switch w {
    case .day: return day
    case .hour: return hour
    case .minute: return minute
    case .second: return second
    }
  }
}

struct TimingsSparkline: Codable {
  let at: String?
  let bucketMs: Double?
  let hours: Int?
  let burnUsdPerHour: [Double?]?
  let tokensPerHour: [Double?]?
  let windows: TimingsSparkWindows?

  var hasData: Bool {
    (burnUsdPerHour ?? []).contains { $0 != nil } || (tokensPerHour ?? []).contains { $0 != nil }
  }

  var buckets: Int { max(burnUsdPerHour?.count ?? 0, tokensPerHour?.count ?? 0) }
}

/// The sparkline resolved for ONE window — what the rows and the plane draw.
struct TimingsSparkData: Equatable {
  let window: TimingsSparkWindow
  let bucketMs: Double?
  let buckets: Int
  let burnUsdPerHour: [Double?]
  let tokensPerHour: [Double?]

  var hasData: Bool {
    burnUsdPerHour.contains { $0 != nil } || tokensPerHour.contains { $0 != nil }
  }
}

/// The chosen SPARK window is the wearer's, persisted in `<data>/timings-window.json`.
enum TimingsWindowStore {
  static let fileName = "timings-window.json"

  private struct Stored: Codable {
    let window: String?
  }

  static func read(dir: URL) -> TimingsSparkWindow {
    guard let data = try? Data(contentsOf: dir.appendingPathComponent(fileName)),
      let stored = try? JSONDecoder().decode(Stored.self, from: data),
      let raw = stored.window, let w = TimingsSparkWindow(rawValue: raw)
    else { return .hour }
    return w
  }

  static func write(_ window: TimingsSparkWindow, dir: URL, now: Date = Date()) {
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let stored = Stored(window: window.rawValue)
    guard let data = try? JSONEncoder().encode(stored) else { return }
    try? data.write(to: dir.appendingPathComponent(fileName), options: .atomic)
  }
}

struct TimingsFeed: Codable {
  let at: String?
  let turns: [TimingsTurn]
  let avg: TimingsAvg?
  let cost: TimingsCost?
  let sparkline: TimingsSparkline?
  let queue: TimingsQueue?
  let working: TimingsWorking?

  static let fileName = "timings.json"

  static func read(file: URL) throws -> TimingsFeed? {
    guard FileManager.default.fileExists(atPath: file.path) else { return nil }
    let data = try Data(contentsOf: file)
    return try JSONDecoder().decode(TimingsFeed.self, from: data)
  }
}

struct TimingsRow: Equatable {
  let label: String
  let value: String
  let emphasis: Bool
  let code: String?
  let priority: String?
  /// the QUEUE/WORKING item a hoverable row stands for (the detail floaty)
  let item: TimingsItemDetail?

  init(
    label: String, value: String, emphasis: Bool, code: String? = nil, priority: String? = nil,
    item: TimingsItemDetail? = nil
  ) {
    self.label = label
    self.value = value
    self.emphasis = emphasis
    self.code = code
    self.priority = priority
    self.item = item
  }
}

enum TimingsText {
  static let empty = "no measurements yet"

  static func duration(_ ms: Double?) -> String {
    guard let ms, ms.isFinite, ms >= 0 else { return "—" }
    if ms < 1000 { return "\(Int(ms.rounded())) ms" }
    if ms < 60_000 { return String(format: "%.2f s", ms / 1000) }
    let whole = Int((ms / 1000).rounded())
    return "\(whole / 60) m \(whole % 60) s"
  }

  static func money(_ usd: Double?) -> String {
    guard let usd, usd.isFinite else { return "—" }
    return String(format: "$%.2f", usd)
  }

  static func tokens(_ n: Double?) -> String {
    guard let n, n.isFinite, n >= 0 else { return "—" }
    if n >= 1_000_000 { return String(format: "%.1f M", n / 1_000_000) }
    if n >= 1_000 { return String(format: "%.0f k", n / 1_000) }
    return String(format: "%.0f", n)
  }

  static func span(_ values: [Double?], _ fmt: (Double?) -> String) -> String {
    let xs = values.compactMap { $0 }.filter { $0.isFinite }
    guard let lo = xs.min(), let hi = xs.max() else { return "—" }
    return "\(fmt(lo)) – \(fmt(hi))"
  }

  static func sparkline(_ feed: TimingsFeed?) -> TimingsSparkline? {
    guard let sp = feed?.sparkline, sp.hasData else { return nil }
    return sp
  }

  /// ONE window's sparkline EXACTLY as the feed states it — NO hour fallback.
  /// The hover floaty draws all four windows at once and must not paint
  /// the hour series under the DAILY title when the feed carries no day window.
  static func sparkWindowData(_ feed: TimingsFeed?, window: TimingsSparkWindow) -> TimingsSparkData? {
    guard let sp = feed?.sparkline else { return nil }
    if let win = sp.windows?[window], win.hasData {
      return TimingsSparkData(
        window: window, bucketMs: win.bucketMs, buckets: win.count,
        burnUsdPerHour: win.burnUsdPerHour ?? [], tokensPerHour: win.tokensPerHour ?? [])
    }
    guard window == .hour, sp.hasData else { return nil }
    return TimingsSparkData(
      window: .hour, bucketMs: sp.bucketMs, buckets: sp.buckets,
      burnUsdPerHour: sp.burnUsdPerHour ?? [], tokensPerHour: sp.tokensPerHour ?? [])
  }

  /// The sparkline resolved for the chosen window. A payload whose writer carries
  /// no `windows` (or no reading in that window) falls back to the hour window —
  /// the graph never goes blank for a window the feed does not have.
  static func sparkData(_ feed: TimingsFeed?, window: TimingsSparkWindow = .hour) -> TimingsSparkData? {
    if let d = sparkWindowData(feed, window: window) { return d }
    if window == .hour { return nil }
    return sparkWindowData(feed, window: .hour)
  }

  static func sparkInsertIndex(_ rows: [TimingsRow]) -> Int? {
    guard let spark = rows.firstIndex(where: { $0.label == "SPARK" }) else { return nil }
    var i = spark + 1
    while i < rows.count,
      rows[i].label.hasPrefix("burn $/") || rows[i].label.hasPrefix("tokens/")
    { i += 1 }
    return i
  }

  static func sparkKey(_ sp: TimingsSparkline?) -> String {
    guard let sp else { return "" }
    func f(_ xs: [Double?]?) -> String {
      (xs ?? []).map { $0.map { String(format: "%.4f", $0) } ?? "—" }.joined(separator: ",")
    }
    return f(sp.burnUsdPerHour) + "|" + f(sp.tokensPerHour)
      + "|d:" + f(sp.windows?.day?.burnUsdPerHour) + "|" + f(sp.windows?.day?.tokensPerHour)
      + "|m:" + f(sp.windows?.minute?.burnUsdPerHour) + "|" + f(sp.windows?.minute?.tokensPerHour)
      + "|s:" + f(sp.windows?.second?.burnUsdPerHour) + "|" + f(sp.windows?.second?.tokensPerHour)
  }

  /// A $ rate rendered at the precision its window needs: a per-second bucket is
  /// ~1e-3 dollars, so sub-cent values keep 4 decimals instead of printing 0.00.
  static func burnRate(_ usd: Double?) -> String {
    guard let usd, usd.isFinite else { return "—" }
    if usd != 0 && abs(usd) < 0.01 { return String(format: "%.4f", usd) }
    return String(format: "%.2f", usd)
  }

  static func hourlyRate(_ cost: TimingsCost) -> String {
    guard let h = cost.hourlyUsd, h.isFinite else { return "—" }
    if let w = cost.hourlyHours, w.isFinite { return String(format: "$%.2f/h over %.2f h", h, w) }
    return String(format: "$%.2f/h", h)
  }

  static func clock(_ iso: String?) -> String {
    guard let iso else { return "—" }
    let tail = iso.split(separator: "T").last.map(String.init) ?? iso
    let parts = tail.split(separator: ".")
    guard let first = parts.first else { return tail }
    let body = first.hasSuffix("Z") ? String(first) : String(first) + "Z"
    return body
  }

  static let queueItemRows = 4

  static let workingItemRows = 16
  static let workingTextMax = 32
  static let workingTitleLines = 2
  static let workingDetailLines = 2

  static func clipLines(_ lines: [String], max: Int) -> [String] {
    guard max > 0, lines.count > max else { return lines }
    var kept = Array(lines.prefix(max))
    var last = kept[max - 1]
    if last.count >= workingTextMax { last = String(last.prefix(workingTextMax - 1)) }
    kept[max - 1] = last.trimmingCharacters(in: .whitespaces) + "…"
    return kept
  }

  static func workingValue(_ item: TimingsWorkingItem) -> String {
    var lines = clipLines(wrap(item.text, max: workingTextMax), max: workingTitleLines)
    if let d = item.detail?.trimmingCharacters(in: .whitespacesAndNewlines), !d.isEmpty {
      lines += clipLines(wrap(d, max: workingTextMax), max: workingDetailLines)
    }
    return lines.joined(separator: "\n")
  }

  static func workingCode(_ item: TimingsWorkingItem) -> String? {
    if let c = item.code, !c.isEmpty { return String(c.prefix(4)) }
    if item.fastlane == true { return "FAST" }
    guard let id = item.id, !id.isEmpty else { return nil }
    return String(id.prefix(4)).uppercased()
  }

  static func queueCode(_ item: TimingsQueueItem) -> String? {
    if let c = item.code, !c.isEmpty { return String(c.prefix(4)) }
    guard let id = item.id, !id.isEmpty else { return nil }
    let disc = String(id.filter { $0.isLetter || $0.isNumber }.prefix(3)).uppercased()
    return "Q" + disc.padding(toLength: 3, withPad: "0", startingAt: 0)
  }

  static func codeParts(_ code: String) -> (head: String, rest: String) {
    (String(code.prefix(1)), String(code.dropFirst()))
  }

  static func shortText(_ text: String?, max: Int = 20) -> String {
    let flat = (text ?? "").split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    if flat.count <= max { return flat }
    let cut = String(flat.prefix(max - 1)).trimmingCharacters(in: .whitespaces)
    return cut + "…"
  }

  static let queueLineChars = 32

  static func wrap(_ text: String?, max: Int = queueLineChars) -> [String] {
    let flat = (text ?? "").split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    guard !flat.isEmpty else { return [""] }
    var lines: [String] = []
    var cur = ""
    for raw in flat.split(separator: " ") {
      var word = String(raw)
      while word.count > max {
        if !cur.isEmpty {
          lines.append(cur)
          cur = ""
        }
        lines.append(String(word.prefix(max)))
        word = String(word.dropFirst(max))
      }
      if word.isEmpty { continue }
      if cur.isEmpty {
        cur = word
      } else if cur.count + 1 + word.count <= max {
        cur += " " + word
      } else {
        lines.append(cur)
        cur = word
      }
    }
    if !cur.isEmpty { lines.append(cur) }
    return lines.isEmpty ? [""] : lines
  }

  static func wrappedText(_ text: String?, max: Int = queueLineChars) -> String {
    wrap(text, max: max).joined(separator: "\n")
  }

  static func rows(_ feed: TimingsFeed?, now: Date = Date(), window: TimingsSparkWindow = .hour) -> [TimingsRow] {
    var rows: [TimingsRow] = []
    if let turn = feed?.turns.first {
      let legs = turn.legs ?? TimingsLegs(
        catchMs: nil, waitMs: nil, replyMs: nil, renderMs: nil, totalMs: nil
      )

      var waitText = duration(legs.waitMs)
      if legs.waitMs == nil, turn.sayAt == nil, let finalAt = TranscriptFeed.instant(turn.at), turn.bootAt == nil {
        let elapsed = now.timeIntervalSince(finalAt) * 1000
        if elapsed >= 0 { waitText = "waiting \(duration(elapsed))…" }
      }
      var replyText = legs.replyMs != nil ? duration(legs.replyMs) : (turn.bootAt != nil ? "…" : "—")
      if legs.replyMs == nil, turn.sayAt == nil, let bootIso = turn.bootAt,
         let bootAt = TranscriptFeed.instant(bootIso) {
        let elapsed = now.timeIntervalSince(bootAt) * 1000
        if elapsed >= 0 { replyText = "waiting \(duration(elapsed))…" }
      }
      let voiceText = legs.renderMs != nil ? duration(legs.renderMs) : (turn.sayAt != nil ? "…" : "—")

      rows = [
        TimingsRow(label: "TIMINGS", value: clock(turn.at), emphasis: false),
        TimingsRow(label: "mic → text", value: duration(legs.catchMs), emphasis: false),
        TimingsRow(label: "wait for run", value: waitText, emphasis: false),
        TimingsRow(label: "reply", value: replyText, emphasis: false),
        TimingsRow(label: "say → voice", value: voiceText, emphasis: false),
        TimingsRow(label: "TOTAL", value: duration(legs.totalMs), emphasis: true),
      ]
      if let avg = feed?.avg, let n = avg.n, n > 0 {
        rows.append(
          TimingsRow(
            label: "avg",
            value: "n=\(n) · total \(duration(avg.totalMs))",
            emphasis: false
          )
        )
      }
    }
    if rows.isEmpty {
      rows = [TimingsRow(label: "TIMINGS", value: empty, emphasis: false)]
    }
    guard let feed else { return rows }
    if let cost = feed.cost {
      rows.append(
        TimingsRow(
          label: "COST",
          value: "\(clock(cost.at)) · \(money(cost.leftUsd)) left",
          emphasis: false
        )
      )
      rows.append(TimingsRow(label: "$/h", value: hourlyRate(cost), emphasis: false))
      rows.append(TimingsRow(label: "last 1 h", value: money(cost.last1hUsd), emphasis: false))
      rows.append(TimingsRow(label: "last 3 h", value: money(cost.last3hUsd), emphasis: false))
      rows.append(TimingsRow(label: "last 24 h", value: money(cost.last24hUsd), emphasis: false))
    }
    if let sp = sparkData(feed, window: window) {
      rows.append(
        TimingsRow(label: "SPARK", value: "last \(sp.buckets) \(sp.window.unit)", emphasis: false))
      rows.append(
        TimingsRow(
          label: "burn $/\(sp.window.unit)",
          value: span(sp.burnUsdPerHour) { burnRate($0) },
          emphasis: false))
      rows.append(
        TimingsRow(
          label: "tokens/\(sp.window.unit)",
          value: span(sp.tokensPerHour) { tokens($0) },
          emphasis: false))
    }
    if let q = feed.queue {
      let waiting = q.waiting ?? 0
      let running = q.running ?? 0
      var head = "\(waiting) waiting"
      if running > 0 { head += " · \(running) running" }
      rows.append(TimingsRow(label: "QUEUE", value: head, emphasis: false))
      if let oldestAt = q.oldestAt, let t = TranscriptFeed.instant(oldestAt) {
        let age = max(0, now.timeIntervalSince(t) * 1000)
        rows.append(TimingsRow(label: "oldest", value: duration(age), emphasis: false))
      }
      for item in (q.items ?? []).prefix(queueItemRows) {
        guard let at = item.at, let t = TranscriptFeed.instant(at) else { continue }
        let age = duration(max(0, now.timeIntervalSince(t) * 1000))
        rows.append(
          TimingsRow(
            label: age, value: wrappedText(item.text), emphasis: false,
            code: queueCode(item), priority: TimingsText.priorityCode(item.priority),
            item: TimingsItemDetail(
              kind: "QUEUE", code: queueCode(item),
              priority: TimingsText.priorityCode(item.priority), text: item.text ?? "",
              detail: nil, at: item.at, count: item.count, id: item.id)))
      }
    }
    if let w = feed.working {
      let running = w.count ?? 0
      let head: String
      if let allowed = w.allowed, allowed > 0 {
        head = "\(running) of \(allowed) running"
      } else {
        head = "\(running) running"
      }
      rows.append(TimingsRow(label: "WORKING", value: head, emphasis: false))
      for item in (w.items ?? []).prefix(workingItemRows) {
        guard let at = item.at, let t = TranscriptFeed.instant(at) else { continue }
        let age = duration(max(0, now.timeIntervalSince(t) * 1000))
        rows.append(
          TimingsRow(
            label: age, value: workingValue(item), emphasis: false,
            code: workingCode(item), priority: TimingsText.priorityCode(item.priority),
            item: TimingsItemDetail(
              kind: "WORKING", code: workingCode(item),
              priority: TimingsText.priorityCode(item.priority), text: item.text ?? "",
              detail: item.detail, at: item.at, count: nil, id: item.id))
        )
      }
    }
    return rows
  }

  static func priorityCode(_ p: String?) -> String? {
    guard let s = p?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty else { return nil }
    return String(s.uppercased().prefix(2))
  }

  static func lines(_ feed: TimingsFeed?, now: Date = Date(), window: TimingsSparkWindow = .hour) -> [String] {
    rows(feed, now: now, window: window).map { row in
      let pad = max(1, 14 - row.label.count)
      let value = row.value.replacingOccurrences(of: "\n", with: " ")
      if let code = row.code {
        let cpad = max(1, 5 - code.count)
        let p = row.priority.map { "\($0) " } ?? ""
        return "\(row.label)\(String(repeating: " ", count: pad))\(code)\(String(repeating: " ", count: cpad))\(p)\(value)"
      }
      return "\(row.label)\(String(repeating: " ", count: pad))\(value)"
    }
  }
}

enum TimingsLayout {
  static let width: CGFloat = 384
  static let padding: CGFloat = 12
  /// the H | M | S window chips, drawn on the SPARK row 
  static let sparkChipX: CGFloat = 80
  static let sparkChipWidth: CGFloat = 20
  static let sparkChipHeight: CGFloat = 13
  static let sparkChipGap: CGFloat = 3
  static let codeColumnX: CGFloat = 76
  static let codeColumnWidth: CGFloat = 34
  static let priorityColumnX: CGFloat = 114
  static let priorityColumnWidth: CGFloat = 16
  static let codeTextGap: CGFloat = 8
  /// where the row's text starts, past the code and priority columns
  static let textColumnX: CGFloat = priorityColumnX + priorityColumnWidth + codeTextGap
  static let margin: CGFloat = 16
  static let lineHeight: CGFloat = 17
  static let fontSize: CGFloat = 11
  static let sparkHeight: CGFloat = 38
  static let sparkGap: CGFloat = 6

  private static func graphHeight(_ sparkAt: Int?) -> CGFloat {
    sparkAt == nil ? 0 : sparkGap + sparkHeight
  }

  static func size(rows: Int, sparkAt: Int? = nil) -> NSSize {
    let n = max(rows, 3)
    return NSSize(
      width: width,
      height: padding * 2 + CGFloat(n) * lineHeight + graphHeight(sparkAt))
  }

  static func rowLines(_ row: TimingsRow) -> Int {
    max(1, row.value.split(separator: "\n", omittingEmptySubsequences: false).count)
  }

  static func rowHeight(_ row: TimingsRow) -> CGFloat {
    CGFloat(rowLines(row)) * lineHeight
  }

  static func size(rows: [TimingsRow], sparkAt: Int? = nil) -> NSSize {
    let n = max(rows.reduce(CGFloat(0)) { $0 + rowHeight($1) }, 3 * lineHeight)
    return NSSize(width: width, height: padding * 2 + n + graphHeight(sparkAt))
  }

  static func rowRect(index: Int, rows: [TimingsRow], sparkAt: Int? = nil) -> NSRect {
    let height = size(rows: rows, sparkAt: sparkAt).height
    let above = rows[..<index].reduce(CGFloat(0)) { $0 + rowHeight($1) }
    let h = rowHeight(rows[index])
    let band: CGFloat = sparkAt.map { index >= $0 ? graphHeight($0) : 0 } ?? 0
    let top = height - padding - above - band
    return NSRect(x: padding, y: top - h, width: width - padding * 2, height: h)
  }

  /// The three window chips on the SPARK row, in TimingsSparkWindow.allCases order.
  static func sparkChipRects(rows: [TimingsRow]) -> [(TimingsSparkWindow, NSRect)] {
    guard let sparkRow = rows.firstIndex(where: { $0.label == "SPARK" }),
      let sparkAt = TimingsText.sparkInsertIndex(rows)
    else { return [] }
    let rect = rowRect(index: sparkRow, rows: rows, sparkAt: sparkAt)
    let y = rect.minY + (lineHeight - sparkChipHeight) / 2
    return TimingsSparkWindow.allCases.enumerated().map { i, w in
      (
        w,
        NSRect(
          x: rect.minX + sparkChipX + CGFloat(i) * (sparkChipWidth + sparkChipGap),
          y: y, width: sparkChipWidth, height: sparkChipHeight)
      )
    }
  }

  static func sparkRect(rows: [TimingsRow], sparkAt: Int) -> NSRect {
    let height = size(rows: rows, sparkAt: sparkAt).height
    let above = rows[..<sparkAt].reduce(CGFloat(0)) { $0 + rowHeight($1) }
    let top = height - padding - above
    return NSRect(
      x: padding, y: top - sparkGap - sparkHeight, width: width - padding * 2, height: sparkHeight)
  }

  static func origin(size: NSSize, screen: NSScreen) -> NSPoint {
    let vis = screen.visibleFrame
    return NSPoint(x: vis.minX + margin, y: vis.maxY - size.height - margin)
  }

  static func rowRect(index: Int, count: Int, sparkAt: Int? = nil) -> NSRect {
    let height = padding * 2 + CGFloat(count) * lineHeight + graphHeight(sparkAt)
    let band: CGFloat = sparkAt.map { index >= $0 ? graphHeight($0) : 0 } ?? 0
    let top = height - padding - CGFloat(index) * lineHeight - band
    return NSRect(x: padding, y: top - lineHeight, width: width - padding * 2, height: lineHeight)
  }

  static func sparkRect(count: Int, sparkAt: Int) -> NSRect {
    let height = padding * 2 + CGFloat(count) * lineHeight + graphHeight(sparkAt)
    let top = height - padding - CGFloat(sparkAt) * lineHeight
    return NSRect(
      x: padding,
      y: top - sparkGap - sparkHeight,
      width: width - padding * 2,
      height: sparkHeight)
  }
}

enum TimingsSparkPlane {
  static func normalise(_ values: [Double?]) -> [Double?] {
    let finite = values.compactMap { $0 }.filter { $0.isFinite && $0 >= 0 }
    guard let peak = finite.max(), peak > 0 else { return values.map { _ in nil } }
    return values.map { v in
      guard let v, v.isFinite, v >= 0 else { return nil }
      return v / peak
    }
  }

  static func segments(_ values: [Double?], in rect: NSRect) -> [[NSPoint]] {
    let norm = normalise(values)
    let n = norm.count
    guard n > 0 else { return [] }
    var out: [[NSPoint]] = []
    var cur: [NSPoint] = []
    for (i, v) in norm.enumerated() {
      guard let v else {
        if !cur.isEmpty { out.append(cur); cur = [] }
        continue
      }
      let x = n == 1 ? rect.midX : rect.minX + CGFloat(i) / CGFloat(n - 1) * rect.width
      cur.append(NSPoint(x: x, y: rect.minY + CGFloat(v) * rect.height))
    }
    if !cur.isEmpty { out.append(cur) }
    return out
  }
}

final class TimingsView: DraggablePanelView {
  var look = SkinLook(skin: nil)
  var feed: TimingsFeed?
  var now = Date()
  var sparkWindow: TimingsSparkWindow = .hour
  /// A QUEUE/WORKING item row is hovered (`nil` = the pointer left the rows):
  /// the panel shows the detail floaty beside the window.
  var onHover: ((TimingsItemDetail?, NSRect) -> Void)?
  /// The SPARK graph is hovered (true + its rect) — the panel shows the
  /// four-window floaty beside the window.
  var onSparkHover: ((Bool, NSRect) -> Void)?
  /// the hover key while the pointer is on the SPARK graph (never an item key)
  static let sparkHoverKey = "\u{2}spark"
  /// The run the workboard points at: its WORKING row is marked
  /// while a workboard WORKING ON row is hovered (or pinned).
  var highlight: RunHighlight?
  private var hoverKey: String?
  private var hoverArea: NSTrackingArea?

  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    // the tracking area is created ONCE. `.inVisibleRect` already
    // keeps it glued to the visible rect, so rebuilding it on every geometry
    // change (render() sets view.frame while the feed reloads) only churns it —
    // and removing a tracking area under the pointer makes AppKit send a
    // mouseExited, which cleared the hover and made the floaty flicker.
    guard hoverArea == nil else { return }
    let area = NSTrackingArea(
      rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
      owner: self, userInfo: nil)
    addTrackingArea(area)
    hoverArea = area
  }

  /// The hoverable item row under a point in this view (a QUEUE or WORKING item
  /// row; headers, oldest and every other row carry no `item`).
  func itemHit(at p: NSPoint) -> (item: TimingsItemDetail, rect: NSRect)? {
    let rows = TimingsText.rows(feed, now: now, window: sparkWindow)
    let sparkAt =
      TimingsText.sparkData(feed, window: sparkWindow) == nil
      ? nil : TimingsText.sparkInsertIndex(rows)
    // the hover target is the WHOLE row band, edge to edge of the
    // window — not only the padded text column (the 12 pt side margins used to
    // clear the hover as the pointer moved along the row).
    let rowWidth = bounds.width > 0 ? bounds.width : TimingsLayout.width
    for (i, row) in rows.enumerated() where row.item != nil {
      let rect = TimingsLayout.rowRect(index: i, rows: rows, sparkAt: sparkAt)
      let band = NSRect(x: 0, y: rect.minY, width: rowWidth, height: rect.height)
      if band.contains(p), let item = row.item { return (item, rect) }
    }
    return nil
  }

  /// The identity of a hoverable item row — what stays the same while the feed
  /// re-renders under a still pointer.
  static func hoverKey(_ item: TimingsItemDetail) -> String {
    "\(item.kind)\u{1}\(item.id ?? item.code ?? item.text)"
  }

  var hasHover: Bool { hoverKey != nil }
  var isSparkHovered: Bool { hoverKey == Self.sparkHoverKey }

  override func mouseMoved(with event: NSEvent) {
    hover(at: convert(event.locationInWindow, from: nil))
  }

  /// The SPARK graph's rect in view coords — nil when the feed has no sparkline
  /// to draw (the graph must exist before it can be hovered).
  func sparkHitRect() -> NSRect? {
    let rows = TimingsText.rows(feed, now: now, window: sparkWindow)
    guard TimingsText.sparkData(feed, window: sparkWindow) != nil,
      let sparkAt = TimingsText.sparkInsertIndex(rows)
    else { return nil }
    return TimingsLayout.sparkRect(rows: rows, sparkAt: sparkAt)
  }

  /// Point the hover at the SPARK graph or the item row under `p` (what a mouse
  /// move does) — the graph first: it sits under the SPARK rows, no item row
  /// overlaps it (the bands are disjoint).
  @discardableResult
  func hover(at p: NSPoint) -> TimingsItemDetail? {
    if let sr = sparkHitRect(), sr.contains(p) {
      if hoverKey != Self.sparkHoverKey {
        let wasItem = hoverKey != nil
        hoverKey = Self.sparkHoverKey
        if wasItem { onHover?(nil, .zero) }
        onSparkHover?(true, sr)
      }
      return nil
    }
    let hit = itemHit(at: p)
    let key = hit.map { Self.hoverKey($0.item) }
    guard key != hoverKey else { return hit?.item }
    let wasSpark = hoverKey == Self.sparkHoverKey
    hoverKey = key
    if wasSpark { onSparkHover?(false, .zero) }
    onHover?(hit?.item, hit?.rect ?? .zero)
    return hit?.item
  }

  override func mouseExited(with event: NSEvent) {
    exited(at: convert(event.locationInWindow, from: nil))
  }

  /// The pointer left (or AppKit says it did) at `p` in this view's coordinates.
  /// a tracking area removed while the pointer is inside makes
  /// AppKit send a mouseExited whose point is still INSIDE the view. Only a real
  /// exit (the point outside the bounds) clears the hover; an exit that lands
  /// inside re-resolves the hover from where the pointer actually is.
  func exited(at p: NSPoint) {
    if bounds.insetBy(dx: 1, dy: 1).contains(p) {
      hover(at: p)
      return
    }
    resetHover()
  }

  /// Re-resolve the hovered row against the CURRENT rows: the feed (a run
  /// starting or ending) or the window size changed under a still pointer, so
  /// the row moved — the floaty follows it, or hides when the item is gone.
  /// dropping the hover on every render hid the floaty a second
  /// after it appeared, because the pointer sends no mouse-moved while still.
  func refreshHover() {
    guard let key = hoverKey else { return }
    if key == Self.sparkHoverKey {
      guard let sr = sparkHitRect() else { resetHover(); return }
      onSparkHover?(true, sr)
      return
    }
    let rows = TimingsText.rows(feed, now: now, window: sparkWindow)
    let sparkAt =
      TimingsText.sparkData(feed, window: sparkWindow) == nil
      ? nil : TimingsText.sparkInsertIndex(rows)
    for (i, row) in rows.enumerated() where row.item != nil {
      guard let item = row.item, Self.hoverKey(item) == key else { continue }
      onHover?(item, TimingsLayout.rowRect(index: i, rows: rows, sparkAt: sparkAt))
      return
    }
    resetHover()
  }

  /// Drop the hover (the window was dragged away or closed): the floaty hides
  /// and the next mouse move over the same row shows it again.
  func resetHover() {
    guard let key = hoverKey else { return }
    hoverKey = nil
    if key == Self.sparkHoverKey { onSparkHover?(false, .zero) } else { onHover?(nil, .zero) }
  }

  override func draw(_ dirtyRect: NSRect) {
    guard let ctx = NSGraphicsContext.current?.cgContext else { return }
    let rows = TimingsText.rows(feed, now: now, window: sparkWindow)
    let spark = TimingsText.sparkData(feed, window: sparkWindow)
    let sparkAt = spark == nil ? nil : TimingsText.sparkInsertIndex(rows)

    let path = CGPath(roundedRect: bounds, cornerWidth: 12, cornerHeight: 12, transform: nil)
    ctx.setFillColor(look.surface.cgColor)
    ctx.addPath(path)
    ctx.fillPath()
    ctx.setStrokeColor(look.accentSoft.cgColor)
    ctx.setLineWidth(1)
    ctx.addPath(path)
    ctx.strokePath()

    let font = SkysuitFont.monospaced(TimingsLayout.fontSize, weight: .regular)
    let bold = SkysuitFont.monospaced(TimingsLayout.fontSize, weight: .semibold)
    for (i, row) in rows.enumerated() {
      let rect = TimingsLayout.rowRect(index: i, rows: rows, sparkAt: sparkAt)
      // the WORKING row the workboard points at: a highlight band
      if let highlight, highlight.matches(row.item) {
        let band = RunHighlight.band(rowRect: rect, bounds: bounds)
        look.accent.withAlphaComponent(0.22).setFill()
        NSBezierPath(roundedRect: band, xRadius: 5, yRadius: 5).fill()
      }
      let ink = row.emphasis ? look.accent : (i == 0 ? look.inkDim : look.ink)
      let attrs: [NSAttributedString.Key: Any] = [
        .font: i == 0 || row.emphasis ? bold : font,
        .foregroundColor: ink,
      ]
      let firstY = rect.maxY - TimingsLayout.lineHeight + 2
      (row.label as NSString).draw(
        at: NSPoint(x: rect.minX, y: firstY), withAttributes: attrs
      )
      if let code = row.code {
        let parts = TimingsText.codeParts(code)
        let codeX = rect.minX + TimingsLayout.codeColumnX
        let codeY = firstY
        var headAttrs = attrs
        headAttrs[.foregroundColor] = look.accent
        (parts.head as NSString).draw(at: NSPoint(x: codeX, y: codeY), withAttributes: headAttrs)
        if !parts.rest.isEmpty {
          let headWidth = (parts.head as NSString).size(withAttributes: attrs).width
          (parts.rest as NSString).draw(
            at: NSPoint(x: codeX + headWidth, y: codeY), withAttributes: attrs)
        }
      }
      if let priority = row.priority {
        var pAttrs = attrs
        if priority == "P1" {
          pAttrs[.foregroundColor] = look.sparkTokens
          pAttrs[.font] = bold
        } else if priority == "P3" {
          pAttrs[.foregroundColor] = look.inkDim
        }
        (priority as NSString).draw(
          at: NSPoint(x: rect.minX + TimingsLayout.priorityColumnX, y: firstY),
          withAttributes: pAttrs)
      }
      let para = NSMutableParagraphStyle()
      para.alignment = row.code == nil ? .right : .left
      let valueAttrs: [NSAttributedString.Key: Any] = [
        .font: i == 0 || row.emphasis ? bold : font,
        .foregroundColor: row.value.hasPrefix("waiting") ? look.accent : ink,
        .paragraphStyle: para,
      ]
      if row.code != nil {
        let textX = rect.minX + TimingsLayout.textColumnX
        let lines = row.value.split(separator: "\n", omittingEmptySubsequences: false)
        for (k, line) in lines.enumerated() {
          (String(line) as NSString).draw(
            at: NSPoint(x: textX, y: firstY - CGFloat(k) * TimingsLayout.lineHeight),
            withAttributes: valueAttrs)
        }
      } else {
        (row.value as NSString).draw(in: rect, withAttributes: valueAttrs)
      }
    }
    if let spark, let sparkAt {
      drawSpark(ctx, spark, in: TimingsLayout.sparkRect(rows: rows, sparkAt: sparkAt))
      drawSparkChips(ctx, rows: rows)
    }
  }

  private func drawSparkChips(_ ctx: CGContext, rows: [TimingsRow]) {
    let font = SkysuitFont.monospaced(9, weight: .semibold)
    for (w, rect) in TimingsLayout.sparkChipRects(rows: rows) {
      let on = w == sparkWindow
      let path = CGPath(roundedRect: rect, cornerWidth: 3, cornerHeight: 3, transform: nil)
      ctx.setFillColor((on ? look.accent : look.surface).cgColor)
      ctx.addPath(path)
      ctx.fillPath()
      ctx.setStrokeColor((on ? look.accent : look.accentSoft).cgColor)
      ctx.setLineWidth(1)
      ctx.addPath(path)
      ctx.strokePath()
      let title = w.chipTitle as NSString
      let attrs: [NSAttributedString.Key: Any] = [
        .font: font,
        .foregroundColor: on ? look.surface : look.inkDim,
      ]
      let size = title.size(withAttributes: attrs)
      title.draw(
        at: NSPoint(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2),
        withAttributes: attrs)
    }
  }

  private func drawSpark(_ ctx: CGContext, _ spark: TimingsSparkData, in rect: NSRect) {
    let legendH: CGFloat = 11
    let plot = NSRect(x: rect.minX, y: rect.minY, width: rect.width, height: max(0, rect.height - legendH))
    ctx.setStrokeColor(look.accentSoft.cgColor)
    ctx.setLineWidth(1)
    ctx.move(to: NSPoint(x: plot.minX, y: plot.minY))
    ctx.addLine(to: NSPoint(x: plot.maxX, y: plot.minY))
    ctx.strokePath()
    let series: [(values: [Double?], color: NSColor)] = [
      (spark.burnUsdPerHour, look.accent),
      (spark.tokensPerHour, look.sparkTokens),
    ]
    for s in series {
      for seg in TimingsSparkPlane.segments(s.values, in: plot) {
        if seg.count == 1 {
          ctx.setFillColor(s.color.cgColor)
          ctx.fillEllipse(in: NSRect(x: seg[0].x - 1.5, y: seg[0].y - 1.5, width: 3, height: 3))
        } else {
          ctx.setStrokeColor(s.color.cgColor)
          ctx.setLineWidth(1.5)
          ctx.move(to: seg[0])
          for p in seg.dropFirst() { ctx.addLine(to: p) }
          ctx.strokePath()
        }
      }
    }
    let font = SkysuitFont.monospaced(9, weight: .regular)
    let legendY = plot.maxY + 1
    ("burn $/\(spark.window.unit)" as NSString).draw(
      at: NSPoint(x: rect.minX, y: legendY),
      withAttributes: [.font: font, .foregroundColor: look.accent])
    let tokenText = "tokens/\(spark.window.unit)" as NSString
    let tw = tokenText.size(withAttributes: [.font: font]).width
    tokenText.draw(
      at: NSPoint(x: rect.maxX - tw, y: legendY),
      withAttributes: [.font: font, .foregroundColor: look.sparkTokens])
  }

}

final class TimingsPanel {
  static let anchorFileName = "timings-panel.json"
  private let panel: NSPanel
  private let view: TimingsView
  private let root: URL
  private let log: (String) -> Void
  private var window: TimingsSparkWindow = .hour
  private var timer: Timer?
  private let detail = TimingsDetailPanel()
  private let sparkDetail = TimingsSparkHoverPanel()
  private var moveObserver: NSObjectProtocol?
  private var hoverShown: String?
  private var sparkHoverShown = false
  /// The hovered item key last reported to `onHoverItem` — the
  /// 0.25 s tick re-resolves the same row, so only a real change is reported.
  private var shownItemKey: String?
  /// The hovered timings item row changed (nil = the pointer left the rows):
  /// the workboard highlights the items that run / queued thought belongs to
  ///.
  var onHoverItem: ((TimingsItemDetail?) -> Void)?
  private(set) var feed: TimingsFeed?
  private(set) var anchor: PanelAnchor?
  private(set) var debugShown = false

  init(root: URL = SkysuitPaths.root(), log: @escaping (String) -> Void = { _ in }) {
    self.root = root
    self.log = log
    let screen = NSScreen.main ?? NSScreen.screens[0]
    let size = TimingsLayout.size(rows: TimingsText.rows(nil))
    let saved = PanelAnchor.read(dir: AgentStatusFile.dataDir(root: root), fileName: Self.anchorFileName)
    let origin: NSPoint
    if let saved {
      origin = saved.clamped(size: size, screen: screen.frame).frame(size: size).origin
    } else {
      origin = TimingsLayout.origin(size: size, screen: screen)
    }
    anchor = saved

    let panel = NSPanel(
      contentRect: NSRect(origin: origin, size: size),
      styleMask: [.borderless, .nonactivatingPanel],
      backing: .buffered,
      defer: false
    )
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.hasShadow = false
    panel.level = .floating
    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
    panel.ignoresMouseEvents = false
    panel.isMovableByWindowBackground = false
    panel.becomesKeyOnlyIfNeeded = true
    // the hover tracking (detail floaty) needs the window to deliver mouse-moved
    panel.acceptsMouseMovedEvents = true

    let view = TimingsView(frame: NSRect(origin: .zero, size: size))
    panel.contentView = view
    self.panel = panel
    self.view = view
    self.window = TimingsWindowStore.read(dir: AgentStatusFile.dataDir(root: root))
    view.sparkWindow = self.window
    view.onMoved = { [weak self] in
      self?.followDraggedFrame()
      // a drag moves the window away from its row — the floaty must not hang
      // in the air where the row used to be (the next mouse move re-opens it)
      self?.view.resetHover()
    }
    view.onDragged = { [weak self] in self?.saveAnchor() }
    view.onClickAt = { [weak self] point in self?.chipClicked(at: point) }
    // hovering a WORKING/QUEUE item row shows its details beside the window
    view.onHover = { [weak self] item, rect in self?.hoverChanged(item, rect) }
    // hovering the SPARK graph shows the four stacked windows beside the window
    view.onSparkHover = { [weak self] on, rect in self?.sparkHoverChanged(on, rect) }
    // a programmatic resize (the feed grew or shrank) moves the rows under a
    // still pointer — re-resolve the hover instead of hiding the floaty
    moveObserver = NotificationCenter.default.addObserver(
      forName: NSWindow.didMoveNotification, object: panel, queue: .main
    ) { [weak self] _ in
      self?.view.refreshHover()
    }
  }

  deinit {
    if let moveObserver { NotificationCenter.default.removeObserver(moveObserver) }
  }

  /// The hovered row changed (or the pointer left the rows): place / hide the
  /// detail floaty beside the timings window.
  private func hoverChanged(_ item: TimingsItemDetail?, _ rectInView: NSRect) {
    // tell the workboard which timings row is hovered (only on a
    // real change — refreshHover re-resolves the same row every 0.25 s)
    let itemKey = item.map { TimingsView.hoverKey($0) }
    if itemKey != shownItemKey {
      shownItemKey = itemKey
      onHoverItem?(item)
    }
    guard let item, let window = view.window else {
      if hoverShown != nil {
        hoverShown = nil
        detail.hide()
        log("timings: hover cleared — detail floaty hidden")
      }
      return
    }
    let rowScreen = window.convertToScreen(view.convert(rectInView, to: nil))
    let screen =
      (panel.screen ?? NSScreen.main ?? NSScreen.screens.first)?.visibleFrame ?? rowScreen
    let key = TimingsView.hoverKey(item)
    if key != hoverShown {
      hoverShown = key
      log("timings: hover \(TimingsDetailLayout.head(for: item)) — detail floaty shown")
    }
    detail.show(
      item: item, now: view.now, rowScreen: rowScreen, cardFrame: panel.frame, screen: screen,
      look: view.look)
  }

  /// The pointer entered/left the SPARK graph: place / hide the four-window
  /// floaty (daily · hourly · minute · second, one graph on top of the other).
  private func sparkHoverChanged(_ on: Bool, _ rectInView: NSRect) {
    guard on, let window = view.window else {
      if sparkHoverShown {
        sparkHoverShown = false
        sparkDetail.hide()
        log("timings: spark hover cleared — 4-window floaty hidden")
      }
      return
    }
    let sparkScreen = window.convertToScreen(view.convert(rectInView, to: nil))
    let screen =
      (panel.screen ?? NSScreen.main ?? NSScreen.screens.first)?.visibleFrame ?? sparkScreen
    if !sparkHoverShown {
      sparkHoverShown = true
      log("timings: spark hover — 4-window floaty shown")
    }
    sparkDetail.show(
      entries: TimingsSparkHoverModel.entries(feed), sparkScreen: sparkScreen,
      cardFrame: panel.frame, screen: screen, look: view.look)
  }

  /// The SPARK window this panel is showing (persisted in <data>/timings-window.json).
  var sparkWindow: TimingsSparkWindow { window }

  /// A click on the H | M | S chips selects the SPARK window and persists it.
  func chipClicked(at point: NSPoint) {
    let rows = TimingsText.rows(feed, now: Date(), window: window)
    guard let hit = TimingsLayout.sparkChipRects(rows: rows).first(where: { $0.1.contains(point) })
    else { return }
    guard hit.0 != window else { return }
    window = hit.0
    view.sparkWindow = window
    TimingsWindowStore.write(window, dir: AgentStatusFile.dataDir(root: root))
    render(feed)
  }

  private func followDraggedFrame() {
    anchor = PanelAnchor.of(panel.frame)
  }

  private func saveAnchor() {
    anchor = PanelAnchor.of(panel.frame)
    guard let anchor else { return }
    PanelAnchor.write(anchor, dir: AgentStatusFile.dataDir(root: root), fileName: Self.anchorFileName)
  }

  private func anchoredFrame(size: NSSize, screen: NSScreen) -> NSRect {
    if let anchor {
      return anchor.clamped(size: size, screen: screen.frame).frame(size: size)
    }
    return NSRect(origin: TimingsLayout.origin(size: size, screen: screen), size: size)
  }

  func show() {
    debugShown = true
    render(feed)
    panel.orderFrontRegardless()
    startTicking()
  }

  func hide() {
    debugShown = false
    view.resetHover()
    hoverShown = nil
    detail.hide()
    sparkHoverShown = false
    sparkDetail.hide()
    panel.orderOut(nil)
    timer?.invalidate()
    timer = nil
  }

  func setDebugShown(_ on: Bool) {
    if on { show() } else { hide() }
  }

  var isVisible: Bool { panel.isVisible }
  var frame: NSRect { panel.frame }

  /// The workboard now points at this run (or at nothing): mark its WORKING row
  /// in the timings window.
  func setHighlight(_ highlight: RunHighlight?) {
    guard view.highlight != highlight else { return }
    view.highlight = highlight
    view.needsDisplay = true
    if let highlight {
      log("timings: mark \(highlight.runId ?? highlight.code ?? "?") — workboard hover")
    } else {
      log("timings: mark cleared")
    }
  }

  func apply(look: SkinLook) {
    view.look = look
    view.needsDisplay = true
    detail.setLook(look)
    sparkDetail.setLook(look)
  }

  func render(_ feed: TimingsFeed?) {
    self.feed = feed
    view.feed = feed
    view.sparkWindow = window
    let rows = TimingsText.rows(feed, now: Date(), window: window)
    let size = TimingsLayout.size(
      rows: rows, sparkAt: TimingsText.sparkInsertIndex(rows))
    let screen = NSScreen.main ?? NSScreen.screens[0]
    panel.setFrame(anchoredFrame(size: size, screen: screen), display: true)
    view.frame = NSRect(origin: .zero, size: size)
    // the feed changed under the pointer — re-resolve the hover against the new
    // rows so the floaty follows its row (or hides when the item is gone)
    view.refreshHover()
    view.needsDisplay = true
  }

  private func startTicking() {
    guard timer == nil else { return }
    let t = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
      guard let self else { return }
      self.view.now = Date()
      self.view.needsDisplay = true
      // the floaty's own age counts while the pointer rests on a row
      if self.view.hasHover { self.view.refreshHover() }
    }
    RunLoop.main.add(t, forMode: .common)
    timer = t
  }
}

final class TimingsController {
  let root: URL
  private let log: (String) -> Void
  private var watcher: FSWatcher?
  private var lastSignature: String?
  private var lastLoggedTurn: String?
  private(set) var feed: TimingsFeed?
  var onChange: ((TimingsFeed?) -> Void)?

  init(root: URL, log: @escaping (String) -> Void = { _ in }) {
    self.root = root
    self.log = log
  }

  var dir: URL { AgentStatusFile.dataDir(root: root) }
  var file: URL { dir.appendingPathComponent(TimingsFeed.fileName) }

  func reload() {
    let read: TimingsFeed?
    do {
      read = try TimingsFeed.read(file: file)
    } catch {
      log("timings: cannot read \(file.path) — \(error.localizedDescription)")
      return
    }
    // The change signature must NOT carry now-derived ages — TimingsText.lines(_:now:)
    // embeds WORKING/QUEUE age labels, and skysuit-timings.mjs rewrites timings.json every
    // 500 ms, so a `now: Date()` signature differed on every reload and one log line
    // re-logged ~2x/s (66 MB). The view's own 0.25 s tick (view.now) redraws ages without
    // a reload; .distantPast keeps the rows stable for structural comparison only.
    let signature = TimingsText.lines(read, now: .distantPast).joined(separator: "\n")
      + "\n" + TimingsText.sparkKey(read?.sparkline)
    guard signature != lastSignature else { return }
    lastSignature = signature
    feed = read
    // Log on the turn identity only (L072 rule: gate the line on what it PRINTS).
    if let turn = read?.turns.first {
      let turnSig = "\(read?.turns.count ?? 0)|\(turn.state ?? "?")|\(turn.at)"
      if turnSig != lastLoggedTurn {
        lastLoggedTurn = turnSig
        log("timings: \(read?.turns.count ?? 0) turn(s) — newest \(turn.state ?? "?") \(TimingsText.clock(turn.at))")
      }
    }
    let callback = onChange
    if Thread.isMainThread { callback?(read) } else { DispatchQueue.main.async { callback?(read) } }
  }

  func startWatching() {
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    watcher = FSWatcher(paths: [dir.path]) { [weak self] in self?.reload() }
    reload()
  }

  func stopWatching() {
    watcher?.stop()
    watcher = nil
  }
}

enum TimingsCLI {
  static func run(_ args: [String]) -> Int32? {
    guard args.contains("--timings") else { return nil }
    let root = SkysuitPaths.root()
    let file = AgentStatusFile.dataDir(root: root).appendingPathComponent(TimingsFeed.fileName)
    do {
      let feed = try TimingsFeed.read(file: file)
      for line in TimingsText.lines(feed) { print(line) }
      return 0
    } catch {
      print("timings: cannot read \(file.path): \(error.localizedDescription)")
      return 1
    }
  }
}
