import AppKit

/// THE WORKBOARD CONVERSATION: clicking a row keeps its details
/// floaty open (active), and the pinned floaty gains a CONVERSATION tab — the
/// thread between the wearer and the agent about that item.
///
/// The thread lives in the data dir (`<data>/workboard-conversation.json`):
/// a map `item key → [message]`. The app appends the wearer's messages
/// (`by: "user"`) when they press Call; the wearer's own sync turns every new
/// message into an ask for the agent, and the agent appends its answer
/// (`by: "agent"`) — optionally `replyTo` one message of the
/// thread (a specific reply) or the conversation as a whole (general).

struct WorkboardMessage: Codable, Equatable {
  let id: String
  let at: String
  let by: String  // "user" | "agent"
  let text: String
  let replyTo: String?

  var isAgent: Bool { by == "agent" }
}

struct WorkboardConversationFile: Codable, Equatable {
  let at: String?
  let threads: [String: [WorkboardMessage]]

  static let empty = WorkboardConversationFile(at: nil, threads: [:])
}

enum WorkboardConversationStore {
  static let fileName = "workboard-conversation.json"

  static func path(in dir: URL) -> URL { dir.appendingPathComponent(fileName) }

  static func read(dir: URL) -> WorkboardConversationFile {
    guard let data = try? Data(contentsOf: path(in: dir)),
      let file = try? JSONDecoder().decode(WorkboardConversationFile.self, from: data)
    else { return .empty }
    return file
  }

  static func thread(for key: String, dir: URL) -> [WorkboardMessage] {
    read(dir: dir).threads[key] ?? []
  }

  /// Append one message to an item's thread (read-modify-write, atomic). Returns
  /// the message written, or nil when the text is empty or the write failed.
  @discardableResult
  static func append(
    key: String, text: String, by: String = "user", replyTo: String? = nil,
    now: Date = Date(), dir: URL
  ) -> WorkboardMessage? {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty, !key.isEmpty else { return nil }
    let iso = isoStamp(now)
    let id = "\(by == "agent" ? "j" : "e")-\(abs(now.timeIntervalSince1970 * 1000))"
    let msg = WorkboardMessage(id: id, at: iso, by: by, text: trimmed, replyTo: replyTo)
    let existing = read(dir: dir)
    var threads = existing.threads
    threads[key, default: []].append(msg)
    let file = WorkboardConversationFile(at: iso, threads: threads)
    guard let data = try? JSONEncoder().encode(file) else { return nil }
    do {
      try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
      try data.write(to: path(in: dir), options: .atomic)
    } catch {
      return nil
    }
    return msg
  }

  /// `2026-12-26T17:30:00.123Z`.
  static func isoStamp(_ d: Date) -> String {
    let f = ISO8601DateFormatter()
    f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return f.string(from: d)
  }
}

/// The conversation tab's pure geometry: one drawn block per message, sized for the
/// floaty's width, the newest kept when the thread outgrows the floaty.
enum WorkboardConversationLayout {
  static let messageGap: CGFloat = 8
  static let headerHeight: CGFloat = 14
  static let replyLineHeight: CGFloat = 14
  static let hintHeight: CGFloat = 28

  static let headerFont = NSFont.systemFont(ofSize: 10.5, weight: .semibold)
  static let replyFont = NSFont.systemFont(ofSize: 10.5, weight: .regular)
  static let messageFont = NSFont.systemFont(ofSize: 12.5, weight: .regular)

  struct Line: Equatable {
    let id: String
    let header: String
    let replyNote: String?
    let body: String
    let height: CGFloat
    let isAgent: Bool
  }

  static func textHeight(_ text: String, font: NSFont, width: CGFloat) -> CGFloat {
    guard !text.isEmpty, width > 0 else { return 0 }
    let r = (text as NSString).boundingRect(
      with: NSSize(width: width, height: .greatestFiniteMagnitude),
      options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: font])
    return ceil(r.height)
  }

  /// One line per message: who + clock, an optional "replying to" note (when the
  /// message answers a specific earlier message), and the wrapped body.
  static func lines(messages: [WorkboardMessage], width: CGFloat) -> [Line] {
    let inner = max(1, width - WorkboardDetailLayout.padX * 2)
    var byId: [String: WorkboardMessage] = [:]
    for m in messages { byId[m.id] = m }
    return messages.map { m in
      let who = m.isAgent ? "Agent" : "You"
      let stamp = WorkboardDetailLayout.clock(m.at).map { " · \($0)" } ?? ""
      var note: String?
      if let rt = m.replyTo, let target = byId[rt] {
        let excerpt = target.text.replacingOccurrences(of: "\n", with: " ")
          .trimmingCharacters(in: .whitespaces)
        let cut = excerpt.count > 44 ? String(excerpt.prefix(43)) + "…" : excerpt
        note = "↳ replying to \(target.isAgent ? "Agent" : "You"): “\(cut)”"
      }
      let body = m.text.trimmingCharacters(in: .whitespacesAndNewlines)
      var h = headerHeight
      if note != nil { h += replyLineHeight }
      h += textHeight(body, font: messageFont, width: inner)
      return Line(
        id: m.id, header: "\(who)\(stamp)", replyNote: note, body: body, height: ceil(h),
        isAgent: m.isAgent)
    }
  }

  /// The natural height of the whole thread (unclamped).
  static func naturalHeight(messages: [WorkboardMessage], width: CGFloat) -> CGFloat {
    let ls = lines(messages: messages, width: width)
    if ls.isEmpty { return hintHeight }
    return ls.reduce(0) { $0 + $1.height } + CGFloat(ls.count - 1) * messageGap
  }

  /// The thread's height inside the floaty: the natural height, clamped to the
  /// body's max (the newest lines are kept when it is clamped).
  static func bodyHeight(messages: [WorkboardMessage], width: CGFloat) -> CGFloat {
    let natural = naturalHeight(messages: messages, width: width)
    return min(WorkboardDetailLayout.conversationBodyMax, max(WorkboardDetailLayout.conversationBodyMin, natural))
  }

  /// The newest lines that fit inside `available` height, oldest first.
  static func visibleLines(_ ls: [Line], available: CGFloat) -> [Line] {
    var total: CGFloat = 0
    var out: [Line] = []
    for line in ls.reversed() {
      let add = line.height + (out.isEmpty ? 0 : messageGap)
      if total + add > available, !out.isEmpty { break }
      total += add
      out.insert(line, at: 0)
    }
    return out
  }
}
