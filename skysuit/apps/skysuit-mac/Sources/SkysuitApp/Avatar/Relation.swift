import Foundation

struct Relation: Codable, Equatable {
  let from: String
  let to: String
  let at: String
  let note: String?
}

struct RelationFeed: Codable {
  let at: String
  let relations: [Relation]
}

enum RelationStore {
  static let fileName = "relations.json"
  static let limit = 48

  static func path(in dir: URL) -> URL { dir.appendingPathComponent(fileName) }

  static func read(dir: URL) -> [Relation] {
    guard let data = try? Data(contentsOf: path(in: dir)) else { return [] }
    return (try? JSONDecoder().decode(RelationFeed.self, from: data).relations) ?? []
  }

  static func write(dir: URL, relations: [Relation]) {
    let feed = RelationFeed(at: TranscriptFeed.isoStamp(), relations: relations)
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    guard let data = try? JSONEncoder().encode(feed) else { return }
    try? data.write(to: path(in: dir), options: .atomic)
  }

  @discardableResult
  static func append(dir: URL, relation: Relation) -> Relation {
    var list = read(dir: dir)
    list.removeAll { $0.from == relation.from && $0.to == relation.to }
    list.append(relation)
    if list.count > limit { list = Array(list.suffix(limit)) }
    write(dir: dir, relations: list)
    return relation
  }

  static func outgoingByRow(
    _ entries: [TranscriptEntry], relations: [Relation]
  ) -> [String: [Relation]] {
    guard !relations.isEmpty else { return [:] }
    var out: [String: [Relation]] = [:]
    for e in entries {
      let id = TranscriptFeed.messageId(e)
      let hits = relations.filter { $0.from == id }
      if !hits.isEmpty { out[TranscriptLayout.entryKey(e)] = hits }
    }
    return out
  }

  static func resolve(_ raw: String, rows: [TranscriptEntry]) -> TranscriptEntry? {
    let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !s.isEmpty else { return nil }
    let id = s.hasPrefix("#") ? String(s.dropFirst()) : s
    if let hit = rows.last(where: { TranscriptFeed.messageId($0) == id }) { return hit }
    return rows.last(where: { $0.endedAt == s || $0.at == s })
  }
}
