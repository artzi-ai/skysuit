import Foundation

enum PhoneLiveFeed {
  static let fileName = "phone-live.json"
  static let staleAfter: TimeInterval = 12

  static func path(in dir: URL) -> URL { dir.appendingPathComponent(fileName) }

  static func read(dir: URL, now: Date = Date()) -> [TranscriptEntry] {
    guard let data = try? Data(contentsOf: path(in: dir)) else { return [] }
    guard let feed = try? JSONDecoder().decode(LiveTranscriptFeed.self, from: data) else { return [] }
    return feed.entries.filter { entry in
      guard entry.interim == true else { return false }
      guard let end = TranscriptFeed.instant(entry.endedAt) else { return false }
      return now.timeIntervalSince(end) <= staleAfter
    }
  }
}
