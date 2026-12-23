import Foundation

struct Reaction: Codable, Equatable {
  let emoji: String
  let at: String
  let askAt: String
  let messageId: String?
}

struct ReactionFeed: Codable {
  let at: String
  let reactions: [Reaction]
}

enum ReactionStore {
  static let fileName = "reactions.json"
  static let limit = 24

  static func path(in dir: URL) -> URL { dir.appendingPathComponent(fileName) }

  static func read(dir: URL) -> [Reaction] {
    guard let data = try? Data(contentsOf: path(in: dir)) else { return [] }
    return (try? JSONDecoder().decode(ReactionFeed.self, from: data).reactions) ?? []
  }

  static func write(dir: URL, reactions: [Reaction]) {
    let feed = ReactionFeed(at: TranscriptFeed.isoStamp(), reactions: reactions)
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    guard let data = try? JSONEncoder().encode(feed) else { return }
    try? data.write(to: path(in: dir), options: .atomic)
  }

  @discardableResult
  static func append(dir: URL, reaction: Reaction) -> Reaction {
    var list = read(dir: dir)
    list.append(reaction)
    if list.count > limit { list = Array(list.suffix(limit)) }
    write(dir: dir, reactions: list)
    return reaction
  }

  static func reaction(for entry: TranscriptEntry, in reactions: [Reaction]) -> Reaction? {
    let id = TranscriptFeed.messageId(entry)
    if let hit = reactions.last(where: { $0.messageId == id }) { return hit }
    return reactions.last(where: { $0.askAt == entry.endedAt || $0.askAt == entry.at })
  }

  static func byRowKey(_ entries: [TranscriptEntry], reactions: [Reaction]) -> [String: Reaction] {
    guard !reactions.isEmpty else { return [:] }
    var out: [String: Reaction] = [:]
    for e in entries {
      if let r = reaction(for: e, in: reactions) { out[TranscriptLayout.entryKey(e)] = r }
    }
    return out
  }
}
