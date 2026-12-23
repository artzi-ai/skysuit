import Foundation

enum SpokenLog {
  static let fileName = "spoken.jsonl"

  static func path(dir: URL) -> URL { dir.appendingPathComponent(fileName) }

  static func append(
    text: String,
    voice: String? = nil,
    durationMs: Int? = nil,
    startedAt: String = TranscriptFeed.isoStamp(),
    root: URL = SkysuitPaths.root()
  ) {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return }
    let dir = TranscriptController.transcriptDir(root: root)
    let file = path(dir: dir)
    var obj: [String: Any] = ["at": startedAt, "text": trimmed]
    if let voice, !voice.isEmpty { obj["voice"] = voice }
    if let durationMs, durationMs > 0 { obj["durationMs"] = durationMs }
    guard let data = try? JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys]) else { return }
    var line = data
    line.append(0x0A)
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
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

  static func recent(dir: URL, maxLines: Int = 8) -> [(at: String, text: String)] {
    let file = path(dir: dir)
    guard let raw = try? String(contentsOf: file, encoding: .utf8) else { return [] }
    var out: [(at: String, text: String)] = []
    for line in raw.split(separator: "\n").suffix(maxLines) {
      guard let d = line.data(using: .utf8),
        let obj = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
        let at = obj["at"] as? String, let text = obj["text"] as? String
      else { continue }
      out.append((at, text))
    }
    return out
  }
}
