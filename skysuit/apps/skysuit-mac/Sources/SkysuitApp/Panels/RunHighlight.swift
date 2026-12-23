import AppKit

/// The join between a WORKING ON row on the workboard and the WORKING row in the
/// timings window: hovering (or pinning) a workboard WORKING ON
/// item MARKS that run in the timings window's WORKING list.
///
/// The two feeds already carry the same run identity — the workboard item's key is
/// `run:<id>` (its `runs` list carries the same id) and each timings WORKING item
/// carries `id` beside its 4-char `code`. The 4-char code is the fallback when a
/// row carries no id.
struct RunHighlight: Equatable {
  let runId: String?
  let code: String?

  init(runId: String?, code: String?) {
    self.runId = runId.flatMap { $0.isEmpty ? nil : $0 }
    self.code = code.flatMap { $0.isEmpty ? nil : $0 }
  }

  /// The run a workboard row stands for — only a WORKING ON row has one.
  static func forWorkboardRow(
    kind: String, key: String, ref: String, runs: [WorkboardRun]
  ) -> RunHighlight? {
    guard kind == "working" else { return nil }
    var runId: String? = nil
    if key.hasPrefix("run:") { runId = String(key.dropFirst(4)) }
    if runId?.isEmpty != false {
      runId = runs.first(where: { $0.state == "running" })?.id ?? runs.first?.id
    }
    let mark = RunHighlight(runId: runId, code: ref)
    return mark.runId == nil && mark.code == nil ? nil : mark
  }

  /// Does this timings WORKING row's item belong to the marked run?
  func matches(_ item: TimingsItemDetail?) -> Bool {
    guard let item, item.kind == "WORKING" else { return false }
    if let runId {
      if let id = item.id, !id.isEmpty { return id == runId }
      // the row carries no id (fastlane) — fall through to the 4-char code
    }
    if let code, let c = item.code, !c.isEmpty {
      return c.caseInsensitiveCompare(code) == .orderedSame
    }
    return false
  }

  /// The band drawn behind the marked row: the whole row band, inset a hair from
  /// the window's edges (the shape the workboard's active row uses).
  static func band(rowRect: NSRect, bounds: NSRect) -> NSRect {
    NSRect(
      x: 4, y: rowRect.minY + 1, width: max(0, bounds.width - 8),
      height: max(0, rowRect.height - 2))
  }
}

extension WorkboardRow {
  /// The run this row points at in the timings window — nil for
  /// any non-WORKING row.
  var runHighlight: RunHighlight? {
    RunHighlight.forWorkboardRow(kind: kind, key: key, ref: ref, runs: runs)
  }
}

/// The REVERSE join: hovering a timings WORKING (run) or QUEUE
/// (waiting thought) row highlights the workboard items it belongs to — the
/// 'working on' / 'open' / 'needs your word' rows the run is on.
///
/// A WORKING row carries the run's `id` and its 4-char `code`: it joins the
/// workboard row whose key is `run:<id>` (the WORKING ON row) and every row whose
/// `runs` history names that run (the OPEN / NEEDS YOUR WORD item it worked on).
/// A QUEUE row is a waiting thought — not a run yet — so it joins on the ask's
/// own words: the workboard rows whose title/detail share enough of them.
struct TimingsHighlight: Equatable {
  let kind: String  // "WORKING" | "QUEUE"
  let id: String?
  let code: String?
  /// the significant words of the row's text (the QUEUE join)
  let words: Set<String>

  init?(item: TimingsItemDetail?) {
    guard let item, item.kind == "WORKING" || item.kind == "QUEUE" else { return nil }
    let id = item.id.flatMap { $0.isEmpty ? nil : $0 }
    let code = item.code.flatMap { $0.isEmpty ? nil : $0 }
    let words = item.kind == "QUEUE" ? TimingsHighlight.words(in: item.text) : []
    if id == nil && code == nil && words.isEmpty { return nil }
    self.kind = item.kind
    self.id = id
    self.code = code
    self.words = words
  }

  /// A short label for the log line (`WORKING TABC` / `QUEUE Q1AB`).
  var label: String { "\(kind) \(code ?? id ?? "?")" }

  /// Does this workboard row belong to the hovered timings row?
  func matches(_ row: WorkboardRow) -> Bool {
    if kind == "WORKING" {
      if let id, !id.isEmpty {
        if row.runs.contains(where: { $0.id == id }) { return true }
        if row.kind == "working", row.key == "run:\(id)" { return true }
      }
      if let code, !code.isEmpty, row.kind == "working",
        row.ref.caseInsensitiveCompare(code) == .orderedSame { return true }
      return false
    }
    guard kind == "QUEUE", !words.isEmpty else { return false }
    let rowWords = TimingsHighlight.words(in: row.title + " " + (row.detail ?? ""))
    let shared = words.intersection(rowWords).count
    // two shared significant words and at least half of the shorter set — a
    // vague one-word echo ("workboard") is not a match
    return shared >= 2 && shared * 2 >= min(words.count, rowWords.count)
  }

  /// The significant words of a text: lowercase alphanumerics, stop words and
  /// words under 3 letters dropped, a trailing plural `s` trimmed so
  /// "lists" meets "list".
  static func words(in text: String) -> Set<String> {
    var out = Set<String>()
    var cur = ""
    func flush() {
      defer { cur = "" }
      guard cur.count >= 3 else { return }
      var w = cur
      if w.count > 4, w.hasSuffix("s"), !w.hasSuffix("ss") { w.removeLast() }
      if stopWords.contains(w) { return }
      out.insert(w)
    }
    for ch in text.lowercased() {
      if ch.isLetter || ch.isNumber { cur.append(ch) } else { flush() }
    }
    flush()
    return out
  }

  private static let stopWords: Set<String> = [
    "the", "and", "for", "with", "that", "this", "from", "into", "onto", "are", "was", "were",
    "have", "has", "had", "not", "but", "you", "your", "our", "its", "his", "her", "they",
    "them", "then", "than", "there", "here", "when", "what", "which", "who", "why", "how",
    "all", "any", "can", "could", "should", "would", "will", "just", "like", "also", "more",
    "most", "some", "one", "out", "off", "per", "via", "use", "used", "using", "make", "made",
    "want", "wants", "need", "needs", "please", "now", "only", "every", "each", "about",
  ]
}
