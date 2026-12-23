import Foundation

/// The support requests the user has sent from the app: one local row per
/// successful send — its server id, kind, the message and when it went — so Settings can
/// list what this Mac has asked for and let the user clear that list.
///
/// Stored as a small JSON array in the app's data dir (`<data>/feedback-sent.json`); newest
/// first. Clearing removes the local list only — what was already sent is the server's.
struct FeedbackSentItem: Codable, Equatable {
  var id: String
  var kind: String
  var email: String
  var message: String
  var subject: String
  var sentAt: String
}

enum FeedbackStore {
  static let fileName = "feedback-sent.json"

  static func path(dataDir: URL) -> URL { dataDir.appendingPathComponent(fileName) }

  static func load(dataDir: URL) -> [FeedbackSentItem] {
    guard let data = try? Data(contentsOf: path(dataDir: dataDir)),
      let items = try? JSONDecoder().decode([FeedbackSentItem].self, from: data)
    else { return [] }
    return items
  }

  /// Record one sent report at the top of the list.
  @discardableResult
  static func record(
    id: String, kind: FeedbackKind, email: String, message: String, sentAt: Date = Date(), dataDir: URL
  ) -> [FeedbackSentItem] {
    var items = load(dataDir: dataDir)
    items.insert(
      FeedbackSentItem(
        id: id, kind: kind.rawValue, email: email, message: message, subject: kind.subject,
        sentAt: iso(sentAt)),
      at: 0)
    save(items, dataDir: dataDir)
    return items
  }

  static func clear(dataDir: URL) {
    try? FileManager.default.removeItem(at: path(dataDir: dataDir))
  }

  /// The email of the newest report — the form prefills it so the user need not retype it.
  static func lastEmail(dataDir: URL) -> String {
    load(dataDir: dataDir).first?.email ?? ""
  }

  /// One line of the message for the Settings list (whitespace collapsed, clipped).
  static func excerpt(_ message: String, max: Int = 140) -> String {
    let flat = message.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    return flat.count <= max ? flat : String(flat.prefix(max - 1)) + "…"
  }

  private static func save(_ items: [FeedbackSentItem], dataDir: URL) {
    try? FileManager.default.createDirectory(at: dataDir, withIntermediateDirectories: true)
    if let data = try? JSONEncoder().encode(items) {
      try? data.write(to: path(dataDir: dataDir), options: .atomic)
    }
  }

  private static func iso(_ date: Date) -> String {
    let f = ISO8601DateFormatter()
    f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return f.string(from: date)
  }
}
