import Foundation

struct TranscriptMark: Codable {
  let act: Bool
  var acknowledged: Bool? = nil
  let by: String
  let reason: String?
  let at: String
}

struct TranscriptDevice: Codable {
  let id: String
  let name: String?
  let role: String?
  let platform: String?
}

struct TranscriptEntry: Codable {
  let at: String
  let sourceId: String
  let sourceKind: String
  var device: TranscriptDevice? = nil
  let startedAt: String
  let endedAt: String
  let speaker: String?
  let speakers: [String]?
  let text: String
  let mark: TranscriptMark?
  var interim: Bool? = nil
  var echo: Bool? = nil
  var echoOf: String? = nil
  var event: String? = nil
  var textOnly: Bool? = nil
  var askAt: String? = nil
  var askAts: [String]? = nil
  var speech: String? = nil
  var speechMs: Int? = nil
  var cutWord: Int? = nil
  var language: String? = nil
  var edited: TranscriptEntryEdit? = nil
}

struct TranscriptEntryEdit: Codable {
  let original: String
  let at: String
  let by: String?
}

enum TranscriptEvent {
  private static let soundWords: [String: String] = [
    "cough": "cough", "coughs": "cough", "coughed": "cough", "coughing": "cough",
    "sigh": "sigh", "sighs": "sigh", "sighed": "sigh", "sighing": "sigh",
    "laugh": "laugh", "laughs": "laugh", "laughed": "laugh", "laughing": "laugh",
    "chuckle": "laugh", "chuckles": "laugh", "chuckling": "laugh",
    "giggle": "laugh", "giggles": "laugh", "giggling": "laugh",
    "sniff": "sniff", "sniffs": "sniff", "sniffing": "sniff",
    "sneeze": "sneeze", "sneezes": "sneeze", "sneezed": "sneeze", "sneezing": "sneeze",
    "yawn": "yawn", "yawns": "yawn", "yawning": "yawn",
  ]

  static func soundKind(_ text: String) -> String? {
    let compact = String(text.lowercased().filter { $0.isLetter })
    if let hit = soundWords[compact] { return hit }
    let words = text.lowercased().split(whereSeparator: { !$0.isLetter }).map(String.init)
    if words.isEmpty { return nil }
    var kinds = Set<String>()
    for w in words {
      guard let hit = soundWords[w] else { return nil }
      kinds.insert(hit)
    }
    return kinds.count == 1 ? kinds.first : nil
  }

  private static let directionRE = try! NSRegularExpression(
    pattern: "\\*+([^*]+?)\\*+|\\(([^)]+?)\\)|\\[([^\\]]+?)\\]")

  static func kind(of text: String) -> String? {
    let raw = text.trimmingCharacters(in: .whitespacesAndNewlines)
    if raw.isEmpty { return nil }
    let re = directionRE
    let ns = raw as NSString
    let matches = re.matches(in: raw, range: NSRange(location: 0, length: ns.length))
    if matches.isEmpty { return soundKind(raw) }
    var first: String? = nil
    for m in matches {
      var content = ""
      for g in 1..<m.numberOfRanges where m.range(at: g).location != NSNotFound {
        content = ns.substring(with: m.range(at: g))
        break
      }
      guard let kind = soundKind(content) else { return nil }
      if let prior = first, prior != kind { return nil }
      first = first ?? kind
    }
    let rest = re.stringByReplacingMatches(in: raw, range: NSRange(location: 0, length: ns.length), withTemplate: " ")
    if rest.rangeOfCharacter(from: .alphanumerics) != nil { return nil }
    return first
  }
}

struct LiveTranscriptFeed: Codable {
  let at: String
  let entries: [TranscriptEntry]
}

enum TranscriptFeed {
  static let fileName = "live.json"

  static func path(in dir: URL) -> URL {
    dir.appendingPathComponent(fileName)
  }

  static func read(dir: URL) throws -> [TranscriptEntry] {
    let file = path(in: dir)
    guard FileManager.default.fileExists(atPath: file.path) else { return [] }
    let data = try Data(contentsOf: file)
    return try JSONDecoder().decode(LiveTranscriptFeed.self, from: data).entries
  }

  static func localDay(_ date: Date = Date(), calendar: Calendar = .current) -> String {
    let f = DateFormatter()
    f.calendar = calendar
    f.timeZone = calendar.timeZone
    f.dateFormat = "yyyy-MM-dd"
    return f.string(from: date)
  }

  static func readDay(dir: URL, day: String) -> [TranscriptEntry] {
    let file = dir.appendingPathComponent("\(day).jsonl")
    guard let data = try? Data(contentsOf: file) else { return [] }
    let dec = JSONDecoder()
    var out: [TranscriptEntry] = []
    for line in data.split(separator: UInt8(ascii: "\n")) {
      if let e = try? dec.decode(TranscriptEntry.self, from: Data(line)) { out.append(e) }
    }
    return out
  }

  static func history(dir: URL, now: Date = Date()) -> [TranscriptEntry] {
    var out: [TranscriptEntry] = []
    for day in [localDay(now), localDay(now.addingTimeInterval(-86400))] {
      out.append(contentsOf: readDay(dir: dir, day: day))
    }
    return out
  }

  static func speakerLabel(_ entry: TranscriptEntry) -> String {
    if let speaker = entry.speaker, !speaker.isEmpty { return speaker }
    switch entry.sourceKind {
    case "microphone": return "mic"
    case "system": return "system"
    case "media": return "media"
    case "device": return entry.device?.name ?? entry.sourceId
    default: return entry.sourceId
    }
  }

  static func isDevice(_ entry: TranscriptEntry) -> Bool {
    entry.sourceKind == "device"
  }

  static func isAgent(_ entry: TranscriptEntry) -> Bool {
    entry.sourceKind == "agent"
  }

  static func isAskRow(_ entry: TranscriptEntry) -> Bool {
    (entry.sourceKind == "microphone" || isDevice(entry)) && !isEcho(entry) && entry.interim != true
  }

  static func isMic(_ entry: TranscriptEntry) -> Bool {
    entry.sourceKind == "microphone" && !isEcho(entry)
  }

  static func otherSource(_ entry: TranscriptEntry) -> Bool {
    entry.sourceKind != "microphone" && !isAgent(entry) && !isDevice(entry)
  }

  static func rowLabel(_ entry: TranscriptEntry) -> String {
    if isEcho(entry) { return "echo · \(speakerLabel(entry))" }
    if isDevice(entry) { return "from \(speakerLabel(entry))" }
    return otherSource(entry) ? "♪ \(speakerLabel(entry))" : speakerLabel(entry)
  }

  static func willAct(_ entry: TranscriptEntry) -> Bool {
    entry.mark?.act == true && entry.mark?.acknowledged != true
  }

  static func acknowledged(_ entry: TranscriptEntry) -> Bool {
    entry.mark?.acknowledged == true
  }

  static func languageTag(_ entry: TranscriptEntry) -> String? {
    guard let raw = entry.language?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
      !raw.isEmpty
    else { return nil }
    if ["en", "eng", "english", "auto", "unknown", "none"].contains(raw) { return nil }
    let names = [
      "he": "HEBREW", "iw": "HEBREW", "ar": "ARABIC", "ru": "RUSSIAN",
      "el": "GREEK", "zh": "CHINESE", "ja": "JAPANESE", "ko": "KOREAN",
      "hi": "HINDI", "th": "THAI", "fa": "PERSIAN", "ur": "URDU",
      "yi": "YIDDISH", "es": "SPANISH", "fr": "FRENCH", "de": "GERMAN",
      "pt": "PORTUGUESE", "it": "ITALIAN",
    ]
    return names[raw] ?? raw.uppercased()
  }

  static func isRTL(_ entry: TranscriptEntry) -> Bool {
    let raw = entry.language?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
    if !raw.isEmpty { return ["he", "iw", "ar", "fa", "ur", "yi", "ps", "sd"].contains(raw) }
    for scalar in entry.text.unicodeScalars {
      let v = scalar.value
      if (0x0590...0x05FF).contains(v) || (0xFB1D...0xFB4F).contains(v) { return true }
      if (0x0600...0x06FF).contains(v) || (0x0750...0x077F).contains(v) { return true }
      if (0x41...0x7A).contains(v) { return false }
    }
    return false
  }

  static func isEcho(_ entry: TranscriptEntry) -> Bool {
    entry.echo == true
  }

  static func isEvent(_ entry: TranscriptEntry) -> Bool {
    eventKind(entry) != nil
  }

  static func eventKind(_ entry: TranscriptEntry) -> String? {
    if let kind = entry.event?.trimmingCharacters(in: .whitespaces), !kind.isEmpty { return kind }
    guard entry.sourceKind == "microphone", !isEcho(entry) else { return nil }
    return TranscriptEvent.kind(of: entry.text)
  }

  static func isTextOnly(_ entry: TranscriptEntry) -> Bool {
    entry.textOnly == true
  }

  static func isCut(_ entry: TranscriptEntry) -> Bool {
    entry.speech == "cut"
  }

  static func isComplete(_ entry: TranscriptEntry) -> Bool {
    entry.speech == "complete"
  }

  static func isSpokenAgent(_ entry: TranscriptEntry) -> Bool {
    isAgent(entry) && !isTextOnly(entry)
  }

  static func turnSeconds(askAt: String?, replyAt: String) -> TimeInterval? {
    guard let askISO = askAt, let ask = instant(askISO), let reply = instant(replyAt) else { return nil }
    let dt = reply.timeIntervalSince(ask)
    return dt >= 0 ? dt : nil
  }

  static func durationLabel(_ seconds: TimeInterval) -> String {
    if seconds < 10 { return String(format: "%.1fs", seconds) }
    let total = Int(seconds.rounded())
    if total < 60 { return "\(total)s" }
    let minutes = total / 60
    let rest = total % 60
    return rest == 0 ? "\(minutes)m" : "\(minutes)m \(rest)s"
  }

  static func heardAt(_ entry: TranscriptEntry) -> String {
    guard isSpokenAgent(entry), entry.speech != nil,
      let end = instant(entry.endedAt), let at = instant(entry.at), end > at
    else { return entry.at }
    return entry.endedAt
  }

  static func turnLabel(_ entry: TranscriptEntry, in entries: [TranscriptEntry] = []) -> String? {
    guard isAgent(entry), entry.interim != true else { return nil }
    var askISO = entry.askAt
    if askISO == nil {
      let mics = entries.filter { isAskRow($0) }
      if let last = fallbackAsk(entry, mics: mics) {
        askISO = last.endedAt
      }
    }
    guard let seconds = turnSeconds(askAt: askISO, replyAt: heardAt(entry)) else { return nil }
    return "took \(durationLabel(seconds))"
  }

  static let fallbackWindow: TimeInterval = 120

  static func fallbackAsk(
    _ entry: TranscriptEntry, mics: [TranscriptEntry]
  ) -> TranscriptEntry? {
    guard let replyStart = instant(entry.startedAt) else { return nil }
    let before = mics.filter { m in
      guard let end = endedInstant(m) else { return false }
      return end <= replyStart && replyStart.timeIntervalSince(end) <= fallbackWindow
    }
    return before.max(by: { (endedInstant($0) ?? .distantPast) < (endedInstant($1) ?? .distantPast) })
  }

  static func askedMessages(
    _ entry: TranscriptEntry, in entries: [TranscriptEntry] = [],
    history: [TranscriptEntry] = []
  ) -> [TranscriptEntry] {
    guard isAgent(entry), entry.interim != true else { return [] }
    var seenMic = Set<String>()
    var mics: [TranscriptEntry] = []
    for m in history + entries where isAskRow(m) {
      let key = "\(m.startedAt)|\(m.sourceId)"
      if seenMic.contains(key) { continue }
      seenMic.insert(key)
      mics.append(m)
    }
    var instants: [String] = entry.askAts ?? []
    if instants.isEmpty, let ask = entry.askAt { instants = [ask] }
    var anchors: [TranscriptEntry] = []
    var seen = Set<String>()
    if !instants.isEmpty {
      for iso in instants {
        guard let m = matchAsk(iso: iso, mics: mics) else { continue }
        let key = "\(m.startedAt)|\(m.sourceId)"
        if seen.contains(key) { continue }
        seen.insert(key)
        anchors.append(m)
      }
    } else if let last = fallbackAsk(entry, mics: mics) {
      anchors.append(last)
    }
    guard !anchors.isEmpty else { return [] }

    let ordered = mics.sorted {
      if $0.startedAt != $1.startedAt { return $0.startedAt < $1.startedAt }
      return $0.at < $1.at
    }
    let agents = (history + entries).filter { isAgent($0) && $0.interim != true }
    var inChain = Set<String>()
    for anchor in anchors {
      let akey = "\(anchor.startedAt)|\(anchor.sourceId)"
      inChain.insert(akey)
      guard let ai = ordered.firstIndex(where: { "\($0.startedAt)|\($0.sourceId)" == akey }) else { continue }
      var idx = ai
      while idx > 0, sameSpokenThought(prev: ordered[idx - 1], next: ordered[idx], agents: agents) {
        idx -= 1
        inChain.insert("\(ordered[idx].startedAt)|\(ordered[idx].sourceId)")
      }
    }
    return ordered.filter { inChain.contains("\($0.startedAt)|\($0.sourceId)") }
  }

  static let thoughtGap: TimeInterval = 0.25

  static func sameSpokenThought(
    prev: TranscriptEntry, next: TranscriptEntry, agents: [TranscriptEntry]
  ) -> Bool {
    guard let pe = endedInstant(prev), let ns = instant(next.startedAt) else { return false }
    let gap = ns.timeIntervalSince(pe)
    guard gap >= -thoughtGap, gap <= thoughtGap else { return false }
    return !agents.contains { a in
      guard let when = instant(a.at) ?? instant(a.startedAt) else { return false }
      return when >= pe && when <= ns
    }
  }

  private static func matchAsk(iso: String, mics: [TranscriptEntry]) -> TranscriptEntry? {
    let exact = mics.filter { $0.endedAt == iso || $0.at == iso }
    if let hit = exact.max(by: { $0.startedAt < $1.startedAt }) { return hit }
    guard let ask = instant(iso) else { return nil }
    let before = mics.filter { m in
      guard let end = endedInstant(m) else { return false }
      return end <= ask
    }
    return before.max(by: { (endedInstant($0) ?? .distantPast) < (endedInstant($1) ?? .distantPast) })
  }

  static let pendingHold: TimeInterval = 300

  static func speechPending(_ entry: TranscriptEntry, now: Date = Date()) -> Bool {
    guard isSpokenAgent(entry), entry.endedAt == entry.startedAt else { return false }
    guard let start = instant(entry.startedAt) else { return false }
    return now.timeIntervalSince(start) < pendingHold
  }

  static func messageId(startedAt: String, sourceId: String) -> String {
    let key = "\(startedAt)|\(sourceId)"
    var hash: UInt64 = 0xcbf29ce484222325
    for byte in key.utf8 {
      hash ^= UInt64(byte)
      hash = hash &* 0x100000001b3
    }
    let alphabet = Array("abcdefghijklmnopqrstuvwxyz0123456789")
    var out = ""
    var n = hash
    for _ in 0..<6 {
      out.append(alphabet[Int(n % 36)])
      n /= 36
    }
    return out
  }

  static func messageId(_ entry: TranscriptEntry) -> String {
    messageId(startedAt: entry.startedAt, sourceId: entry.sourceId)
  }

  private static let isoFractional: ISO8601DateFormatter = {
    let f = ISO8601DateFormatter()
    f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return f
  }()
  private static let isoWhole: ISO8601DateFormatter = {
    let f = ISO8601DateFormatter()
    f.formatOptions = [.withInternetDateTime]
    return f
  }()

  static func isoStamp(_ date: Date = Date()) -> String {
    isoFractional.string(from: date)
  }

  static func instant(_ iso: String) -> Date? {
    isoFractional.date(from: iso) ?? isoWhole.date(from: iso)
  }

  static func endedInstant(_ entry: TranscriptEntry) -> Date? {
    instant(entry.endedAt) ?? instant(entry.startedAt) ?? instant(entry.at)
  }

  static func line(_ entry: TranscriptEntry) -> String {
    let mark = entry.interim == true ? "[ ~ ]" : (isEcho(entry) ? "[ECH]" : (isEvent(entry) ? "[EVT]" : (isTextOnly(entry) ? "[TXT]" : (isCut(entry) ? "[CUT]" : (willAct(entry) ? "[ACT]" : (acknowledged(entry) ? "[ACK]" : "[   ]"))))))
    let cut = isCut(entry) ? " — CUT at word \(entry.cutWord.map { "\($0)" } ?? "?")" : ""
    let text = eventKind(entry).map { "*\($0)*" } ?? entry.text
    return "\(mark) #\(messageId(entry)) \(rowLabel(entry)): \(text)\(cut)"
  }
}

enum TranscriptCLI {
  static func run(_ args: [String]) -> Int32? {
    guard args.contains("--transcript") else { return nil }
    let root = SkysuitPaths.root()
    let dir = TranscriptController.transcriptDir(root: root)
    do {
      let live = try TranscriptFeed.read(dir: dir)
      let entries = AgentChatFeed.merged(live: live, agent: AgentChatFeed.read(dir: dir))
      if entries.isEmpty {
        print("transcript: empty — no \(TranscriptFeed.fileName) under \(dir.path)")
        return 0
      }
      for entry in entries { print(TranscriptFeed.line(entry)) }
      return 0
    } catch {
      print("transcript: cannot read \(TranscriptFeed.path(in: dir).path): \(error.localizedDescription)")
      return 1
    }
  }
}

final class TranscriptController {
  let root: URL
  private let log: (String) -> Void
  private(set) var entries: [TranscriptEntry] = []
  private(set) var history: [TranscriptEntry] = []
  private var watcher: FSWatcher?
  private var lastSignature: String?
  var onChange: (([TranscriptEntry], [TranscriptEntry], [String: Reaction], [Relation]) -> Void)?

  init(root: URL, log: @escaping (String) -> Void = { _ in }) {
    self.root = root
    self.log = log
  }

  static func transcriptDir(root: URL) -> URL {
    SkysuitPaths.dataDir(root: root).appendingPathComponent("transcript", isDirectory: true)
  }

  var dir: URL { TranscriptController.transcriptDir(root: root) }

  func reload() {
    let read: [TranscriptEntry]
    do {
      let live = try TranscriptFeed.read(dir: dir)
      let spoken = SpokenLog.recent(dir: dir)
      let phoneLive = PhoneLiveFeed.read(dir: dir).filter { e in
        !WireServer.interimIsEcho(
          text: e.text,
          startedAt: e.startedAt ?? e.at ?? "",
          endedAt: e.endedAt ?? "",
          spoken: spoken)
      }
      read = AgentChatFeed.merged(live: live + phoneLive, agent: AgentChatFeed.read(dir: dir))
    } catch {
      log("transcript: cannot read \(TranscriptFeed.path(in: dir).path) — \(error.localizedDescription)")
      return
    }
    let reactions = ReactionStore.read(dir: dir)
    let reactionByRow = ReactionStore.byRowKey(read, reactions: reactions)
    let relations = RelationStore.read(dir: dir)
    let signature = read.map {
      "\($0.at)|\($0.sourceId)|\($0.text)|\($0.endedAt)|\($0.sourceKind)|\(TranscriptFeed.willAct($0))|\(TranscriptFeed.acknowledged($0))|\($0.mark?.at ?? "")|\($0.interim == true)|\(TranscriptFeed.isEcho($0))|\(TranscriptFeed.isTextOnly($0))|\($0.askAt ?? "")|\((($0.askAts ?? [])).joined(separator: ","))|\($0.speech ?? "")|\($0.cutWord.map { "\($0)" } ?? "")|\(reactionByRow[TranscriptLayout.entryKey($0)]?.emoji ?? "")"
    }.joined(separator: "\n")
      + "\nrel|" + relations.map { "\($0.from)>\($0.to)@\($0.at)" }.joined(separator: ",")
    guard signature != lastSignature else { return }
    lastSignature = signature
    entries = read
    history = TranscriptFeed.history(dir: dir)
    let act = read.filter { TranscriptFeed.willAct($0) }.count
    log("transcript: \(read.count) entry(ies) — \(act) will act")
    let callback = onChange
    let hist = history
    if Thread.isMainThread {
      callback?(read, hist, reactionByRow, relations)
    } else {
      DispatchQueue.main.async { callback?(read, hist, reactionByRow, relations) }
    }
  }

  func startWatching() {
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    watcher = FSWatcher(paths: [dir.path], ignoreSelf: false) { [weak self] in self?.reload() }
    reload()
  }

  func stopWatching() {
    watcher?.stop()
    watcher = nil
  }
}
