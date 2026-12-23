import AppKit
import Foundation

/// Model autocomplete: the Model field is an editable combo box whose
/// suggestions are the provider's own model catalogue — OpenRouter's public list, Gemini's
/// models, the local Ollama/OpenAI-compatible `/models`. Typing narrows the list and completes
/// the match inline; any id the user types by hand still wins (the field stays editable).
///
/// The pure parts — the catalogue URL and headers, the three response shapes, and the
/// filtering — live here so the tests can drive them without a window or a network.
enum ModelCatalogue {
  /// The most suggestions one field shows — a filtered list stays readable.
  static let maxSuggestions = 60

  struct Source: Equatable {
    let url: URL
    let headers: [String: String]
  }

  /// The catalogue endpoint for a provider. OpenRouter's `/models` needs no key; Gemini's
  /// takes the provider key as `x-goog-api-key`; OpenAI's takes `Authorization: Bearer`;
  /// Anthropic's takes `x-api-key` + the version header; Local asks its own base URL for
  /// `/models` (Ollama serves `/v1/models`).
  static func source(preset: ModelProviderPreset, baseUrl: String, key: String?) -> Source? {
    switch preset {
    case .openrouter:
      guard let url = URL(string: EchoModelPing.openRouterBase + "/models") else { return nil }
      return Source(url: url, headers: ["Content-Type": "application/json"])
    case .openai:
      guard let url = URL(string: EchoModelPing.openAIBase + "/models") else { return nil }
      var headers = ["Content-Type": "application/json"]
      if let key = trimmed(key) { headers["Authorization"] = "Bearer \(key)" }
      return Source(url: url, headers: headers)
    case .anthropic:
      guard let url = URL(string: EchoModelPing.anthropicBase + "/models") else { return nil }
      var headers = [
        "Content-Type": "application/json",
        "anthropic-version": EchoModelPing.anthropicVersion,
      ]
      if let key = trimmed(key) { headers["x-api-key"] = key }
      return Source(url: url, headers: headers)
    case .gemini:
      guard let url = URL(string: EchoModelPing.geminiBase + "/models") else { return nil }
      var headers = ["Content-Type": "application/json"]
      if let key = trimmed(key) { headers["x-goog-api-key"] = key }
      return Source(url: url, headers: headers)
    case .local:
      let configured = baseUrl.trimmingCharacters(in: .whitespacesAndNewlines)
      var base = configured.isEmpty ? preset.defaultBaseURL : configured
      while base.hasSuffix("/") { base.removeLast() }
      guard let url = URL(string: base + "/models"),
        let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https"
      else { return nil }
      return Source(url: url, headers: ["Content-Type": "application/json"])
    }
  }

  private static func trimmed(_ s: String?) -> String? {
    let t = (s ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    return t.isEmpty ? nil : t
  }

  /// Parse each provider's own response shape into model ids (deduped, sorted).
  /// OpenRouter / OpenAI / Anthropic: {"data":[{"id":"…"}]} · Gemini: {"models":[{"name":"models/…"}]} ·
  /// Ollama's OpenAI-compatible shape: {"data":[{"id":"…"}]} · Ollama's /api/tags: {"models":[{"name":"…"}]}.
  static func parse(preset: ModelProviderPreset, data: Data) -> [String] {
    guard let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return [] }
    var ids: [String] = []
    switch preset {
    case .gemini:
      if let rows = obj["models"] as? [[String: Any]] {
        for row in rows {
          guard let name = row["name"] as? String else { continue }
          let prefix = "models/"
          ids.append(name.hasPrefix(prefix) ? String(name.dropFirst(prefix.count)) : name)
        }
      }
    case .openrouter, .openai, .anthropic:
      if let rows = obj["data"] as? [[String: Any]] {
        ids = rows.compactMap { $0["id"] as? String }
      }
    case .local:
      if let rows = obj["data"] as? [[String: Any]] {
        ids = rows.compactMap { $0["id"] as? String }
      } else if let rows = obj["models"] as? [[String: Any]] {
        ids = rows.compactMap { $0["name"] as? String }
      }
    }
    return Array(Set(ids.filter { !$0.isEmpty })).sorted()
  }

  /// Narrow `items` to what the user typed: case-insensitive, prefix matches first and then
  /// substring matches (each in the list's own order), at most `limit`. An empty query is the
  /// head of the whole list.
  static func filter(_ items: [String], query: String, limit: Int = maxSuggestions) -> [String] {
    let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    guard !q.isEmpty else { return Array(items.prefix(limit)) }
    var prefix: [String] = []
    var contains: [String] = []
    for item in items {
      let lower = item.lowercased()
      if lower.hasPrefix(q) {
        if prefix.count < limit { prefix.append(item) }
      } else if lower.contains(q) {
        if contains.count < limit { contains.append(item) }
      }
    }
    return Array((prefix + contains).prefix(limit))
  }

  /// The list used before the catalogue arrives (or when it cannot be fetched): the
  /// provider's own default model — never a made-up id.
  static func fallback(preset: ModelProviderPreset) -> [String] {
    [preset.defaultModel]
  }

  /// Fetch the provider's catalogue once. Never throws: an offline box, a missing key or a
  /// 4xx returns [] so the field keeps its fallback list.
  static func fetch(preset: ModelProviderPreset, baseUrl: String, key: String?) async -> [String] {
    guard let source = source(preset: preset, baseUrl: baseUrl, key: key) else { return [] }
    var request = URLRequest(url: source.url)
    request.httpMethod = "GET"
    request.timeoutInterval = 8
    for (name, value) in source.headers { request.setValue(value, forHTTPHeaderField: name) }
    guard let (data, response) = try? await URLSession.shared.data(for: request),
      let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode)
    else { return [] }
    return parse(preset: preset, data: data)
  }
}

/// One cached catalogue per provider (Local also keys on its base URL — a second endpoint
/// has a different model list). A failed fetch is NOT cached, so the next page open retries.
final class ModelCatalogueCache {
  static let shared = ModelCatalogueCache()

  private var store: [String: [String]] = [:]

  private func cacheKey(preset: ModelProviderPreset, baseUrl: String) -> String {
    guard preset == .local else { return preset.rawValue }
    return preset.rawValue + "|" + baseUrl.trimmingCharacters(in: .whitespacesAndNewlines)
  }

  func cached(preset: ModelProviderPreset, baseUrl: String) -> [String]? {
    store[cacheKey(preset: preset, baseUrl: baseUrl)]
  }

  /// Returns the cached list, or fetches it from the provider. An empty result (a failed
  /// fetch) is returned but not remembered.
  func load(preset: ModelProviderPreset, baseUrl: String, key: String?) async -> [String] {
    let k = cacheKey(preset: preset, baseUrl: baseUrl)
    if let hit = store[k] { return hit }
    let ids = await ModelCatalogue.fetch(preset: preset, baseUrl: baseUrl, key: key)
    if !ids.isEmpty { store[k] = ids }
    return ids
  }
}

/// The combo box's data source: the full catalogue for the provider plus the current
/// narrowing. `update(query:)` recomputes the matches; `completedString` fills the rest of
/// a prefix match inline when the user types (NSComboBox's `completes`).
final class ModelComboSource: NSObject, NSComboBoxDataSource {
  private(set) var all: [String]
  private(set) var matches: [String]
  let limit: Int

  init(all: [String], query: String = "", limit: Int = ModelCatalogue.maxSuggestions) {
    self.all = all
    self.limit = limit
    self.matches = ModelCatalogue.filter(all, query: query, limit: limit)
  }

  /// Swap in a freshly fetched catalogue, keeping the current query's narrowing.
  func setAll(_ items: [String], query: String) {
    all = items
    matches = ModelCatalogue.filter(items, query: query, limit: limit)
  }

  @discardableResult
  func update(query: String) -> [String] {
    matches = ModelCatalogue.filter(all, query: query, limit: limit)
    return matches
  }

  func numberOfItems(in comboBox: NSComboBox) -> Int { matches.count }

  func comboBox(_ comboBox: NSComboBox, objectValueForItemAt index: Int) -> Any? {
    matches.indices.contains(index) ? matches[index] : nil
  }

  func comboBox(_ comboBox: NSComboBox, indexOfItemWithStringValue string: String) -> Int {
    matches.firstIndex(of: string) ?? NSNotFound
  }

  /// The inline completion: the first match that starts with what was typed, when it adds
  /// something. nil (no completion) when the text is empty or already a full match.
  func comboBox(_ comboBox: NSComboBox, completedString string: String) -> String? {
    let q = string.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    guard !q.isEmpty else { return nil }
    return matches.first {
      let lower = $0.lowercased()
      return lower.hasPrefix(q) && lower != q
    }
  }
}

/// The field's delegate: as the text changes, narrow the list so the drop-down shows the
/// matches (and the inline completion follows the same filtered list).
final class ModelComboDelegate: NSObject, NSComboBoxDelegate {
  let source: ModelComboSource

  init(source: ModelComboSource) {
    self.source = source
    super.init()
  }

  func controlTextDidChange(_ obj: Notification) {
    guard let box = obj.object as? NSComboBox else { return }
    let before = source.matches
    let after = source.update(query: box.stringValue)
    if before != after { box.reloadData() }
  }
}

/// Build the model combo box: editable, completes inline, its list = `source`.
enum ModelComboField {
  static func make(
    text: String, placeholder: String, source: ModelComboSource, delegate: ModelComboDelegate
  ) -> NSComboBox {
    let box = NSComboBox(frame: .zero)
    box.translatesAutoresizingMaskIntoConstraints = false
    box.font = NSFont.systemFont(ofSize: 13, weight: .regular)
    box.placeholderString = placeholder
    box.stringValue = text
    box.isEditable = true
    box.completes = true
    box.usesDataSource = true
    box.dataSource = source
    box.delegate = delegate
    box.numberOfVisibleItems = 12
    box.hasVerticalScroller = true
    box.reloadData()
    return box
  }
}
