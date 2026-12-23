import Foundation

struct SpeechOutcome: Equatable {
  let word: Int?
  let spokenWords: Int?
  let totalWords: Int
  let spokenText: String?
  let unspokenText: String?
}

enum SpeechReceiptMath {
  static func outcome(tokens: [String], spans: [KaraokeWordSpan], playedMs: Int) -> SpeechOutcome {
    guard !tokens.isEmpty else {
      return SpeechOutcome(word: nil, spokenWords: 0, totalWords: 0, spokenText: "", unspokenText: "")
    }
    let spoken = KaraokeMath.spokenIndices(tokens)
    let total = spoken.count
    let spans =
      spans.count == tokens.count
      ? spans
      : KaraokeMath.estimateSpans(tokens: tokens, durationMs: max(playedMs, 1))
    var last: Int?
    for i in spoken where Double(spans[i].startMs) <= Double(playedMs) { last = i }
    guard let w = last else {
      return SpeechOutcome(
        word: nil, spokenWords: 0, totalWords: total,
        spokenText: "", unspokenText: tokens.joined(separator: " ")
      )
    }
    let said = tokens[...w].joined(separator: " ")
    let rest = w + 1 < tokens.count ? tokens[(w + 1)...].joined(separator: " ") : ""
    let count = spoken.filter { $0 <= w }.count
    return SpeechOutcome(
      word: w, spokenWords: count, totalWords: total, spokenText: said, unspokenText: rest
    )
  }

  static func outcome(text: String, durationMs: Int, playedMs: Int) -> SpeechOutcome {
    let tokens = TranscriptInkMath.words(text)
    guard !tokens.isEmpty else {
      return SpeechOutcome(word: nil, spokenWords: 0, totalWords: 0, spokenText: "", unspokenText: "")
    }
    let spans = KaraokeMath.estimateSpans(tokens: tokens, durationMs: max(durationMs, 1))
    return outcome(tokens: tokens, spans: spans, playedMs: playedMs)
  }

  static func complete(text: String) -> SpeechOutcome {
    let tokens = TranscriptInkMath.words(text)
    let spoken = KaraokeMath.spokenIndices(tokens)
    return SpeechOutcome(
      word: tokens.isEmpty ? nil : tokens.count - 1,
      spokenWords: spoken.count,
      totalWords: spoken.count,
      spokenText: text,
      unspokenText: ""
    )
  }

  static func unknown(text: String) -> SpeechOutcome {
    let tokens = TranscriptInkMath.words(text)
    let spoken = KaraokeMath.spokenIndices(tokens)
    return SpeechOutcome(
      word: nil, spokenWords: nil, totalWords: spoken.count, spokenText: nil, unspokenText: nil
    )
  }
}

enum SpeechReceipt {
  static let fileName = "receipts.jsonl"

  static func path(dir: URL) -> URL { dir.appendingPathComponent(fileName) }

  static func append(
    dir: URL,
    id: String,
    at: String,
    endedAt: String,
    state: String,
    text: String,
    outcome: SpeechOutcome,
    durationMs: Int? = nil,
    playedMs: Int? = nil,
    reason: String? = nil,
    agent: Bool = true,
    speaker: String? = nil
  ) {
    var obj: [String: Any] = [
      "id": id, "at": at, "endedAt": endedAt, "state": state, "text": text,
      "totalWords": outcome.totalWords, "agent": agent,
    ]
    if let durationMs { obj["durationMs"] = durationMs }
    if let playedMs { obj["playedMs"] = playedMs }
    if let w = outcome.word { obj["word"] = w }
    if let n = outcome.spokenWords { obj["spokenWords"] = n }
    if let s = outcome.spokenText { obj["spokenText"] = s }
    if let s = outcome.unspokenText { obj["unspokenText"] = s }
    if let reason { obj["reason"] = reason }
    if let speaker, !speaker.isEmpty { obj["speaker"] = speaker }
    guard let data = try? JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys])
    else { return }
    var line = data
    line.append(0x0A)
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let file = path(dir: dir)
    if FileManager.default.fileExists(atPath: file.path),
      let fh = try? FileHandle(forWritingTo: file)
    {
      defer { try? fh.close() }
      _ = try? fh.seekToEnd()
      try? fh.write(contentsOf: line)
    } else {
      try? line.write(to: file, options: .atomic)
    }
  }

  static func read(dir: URL, limit: Int = 20, id: String? = nil) -> [[String: Any]] {
    guard let raw = try? String(contentsOf: path(dir: dir), encoding: .utf8) else { return [] }
    var out: [[String: Any]] = []
    for line in raw.split(separator: "\n") {
      guard let d = line.data(using: .utf8),
        let obj = try? JSONSerialization.jsonObject(with: d) as? [String: Any]
      else { continue }
      if let id, (obj["id"] as? String) != id { continue }
      out.append(obj)
    }
    if limit > 0, out.count > limit { out = Array(out.suffix(limit)) }
    return out
  }

  static func describe(_ r: [String: Any]) -> String {
    let state = (r["state"] as? String) ?? "?"
    let id = (r["id"] as? String) ?? ""
    let at = (r["at"] as? String) ?? ""
    if state == "cut" {
      let word = (r["word"] as? NSNumber)?.intValue
      let said = (r["spokenText"] as? String) ?? "?"
      let unsaid = (r["unspokenText"] as? String) ?? "?"
      let why = (r["reason"] as? String).map { " (\($0))" } ?? ""
      let w = word.map { " at word \($0)" } ?? " (word unknown)"
      return "CUT \(id) \(at)\(why)\(w) — said: \"\(said)\" · NOT said: \"\(unsaid)\""
    }
    return "complete \(id) \(at) — \(r["text"] as? String ?? "")"
  }
}
