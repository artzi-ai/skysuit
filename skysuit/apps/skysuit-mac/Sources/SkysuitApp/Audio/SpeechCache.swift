import Foundation

enum SpeechCache {
  struct Cached: Equatable {
    let wav: Data
    let words: [KaraokeWordSpan]
    let durationMs: Int
  }

  static let dirName = "speech"

  static func defaultDir(root: URL = SkysuitPaths.root()) -> URL {
    TranscriptController.transcriptDir(root: root)
      .appendingPathComponent(dirName, isDirectory: true)
  }

  static func fileBase(_ key: String) -> String {
    let parts = key.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false)
    if parts.count == 2 {
      return TranscriptFeed.messageId(startedAt: String(parts[0]), sourceId: String(parts[1]))
    }
    return TranscriptFeed.messageId(startedAt: key, sourceId: "speech")
  }

  static func wavURL(key: String, dir: URL = defaultDir()) -> URL {
    dir.appendingPathComponent("\(fileBase(key)).wav")
  }

  static func jsonURL(key: String, dir: URL = defaultDir()) -> URL {
    dir.appendingPathComponent("\(fileBase(key)).json")
  }

  static func save(
    key: String, wav: Data, words: [KaraokeWordSpan], durationMs: Int,
    dir: URL = defaultDir()
  ) {
    guard !key.isEmpty, !wav.isEmpty else { return }
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let obj: [String: Any] = [
      "key": key,
      "durationMs": max(0, durationMs),
      "words": words.map { ["startMs": $0.startMs, "endMs": $0.endMs] },
    ]
    guard let json = try? JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys]) else { return }
    try? wav.write(to: wavURL(key: key, dir: dir), options: .atomic)
    try? json.write(to: jsonURL(key: key, dir: dir), options: .atomic)
  }

  static func load(key: String, dir: URL = defaultDir()) -> Cached? {
    guard !key.isEmpty else { return nil }
    guard let json = try? Data(contentsOf: jsonURL(key: key, dir: dir)),
      let obj = try? JSONSerialization.jsonObject(with: json) as? [String: Any]
    else { return nil }
    guard (obj["key"] as? String) == key else { return nil }
    guard let wav = try? Data(contentsOf: wavURL(key: key, dir: dir)), !wav.isEmpty else { return nil }
    let raw = (obj["words"] as? [[String: Any]]) ?? []
    let words = raw.compactMap { w -> KaraokeWordSpan? in
      guard let s = w["startMs"] as? NSNumber, let e = w["endMs"] as? NSNumber else { return nil }
      return KaraokeWordSpan(startMs: s.intValue, endMs: e.intValue)
    }
    let durationMs = (obj["durationMs"] as? NSNumber)?.intValue ?? 0
    return Cached(wav: wav, words: words, durationMs: durationMs)
  }
}
