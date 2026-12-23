import AppKit
import XCTest
@testable import SkysuitApp

/// Model autocomplete: the catalogue's per-provider URL + response shapes and
/// the narrowing the combo box shows as the user types. No window, no network.
final class ModelAutocompleteTests: XCTestCase {
  // MARK: — the provider's catalogue endpoint

  func testOpenRouterCatalogueNeedsNoKey() {
    let src = ModelCatalogue.source(preset: .openrouter, baseUrl: "", key: nil)
    XCTAssertEqual(src?.url.absoluteString, "https://openrouter.ai/api/v1/models")
    XCTAssertEqual(src?.headers["Authorization"], nil)
  }

  func testGeminiCatalogueCarriesTheKey() {
    let src = ModelCatalogue.source(preset: .gemini, baseUrl: "", key: "  AIza-test  ")
    XCTAssertEqual(src?.url.absoluteString, "https://generativelanguage.googleapis.com/v1beta/models")
    XCTAssertEqual(src?.headers["x-goog-api-key"], "AIza-test")
    XCTAssertNil(ModelCatalogue.source(preset: .gemini, baseUrl: "", key: "   ")?.headers["x-goog-api-key"])
  }

  func testOpenAICatalogueCarriesTheBearerKey() {
    let src = ModelCatalogue.source(preset: .openai, baseUrl: "", key: "  sk-oai  ")
    XCTAssertEqual(src?.url.absoluteString, "https://api.openai.com/v1/models")
    XCTAssertEqual(src?.headers["Authorization"], "Bearer sk-oai")
    XCTAssertNil(ModelCatalogue.source(preset: .openai, baseUrl: "", key: "   ")?.headers["Authorization"])
  }

  func testAnthropicCatalogueCarriesTheKeyAndVersionHeader() {
    let src = ModelCatalogue.source(preset: .anthropic, baseUrl: "", key: "  sk-ant  ")
    XCTAssertEqual(src?.url.absoluteString, "https://api.anthropic.com/v1/models")
    XCTAssertEqual(src?.headers["x-api-key"], "sk-ant")
    XCTAssertEqual(src?.headers["anthropic-version"], "2023-06-01")
    XCTAssertNil(ModelCatalogue.source(preset: .anthropic, baseUrl: "", key: nil)?.headers["x-api-key"])
  }

  func testParseOpenAIAndAnthropicTakeTheDataIds() {
    let json = #"{"data":[{"id":"gpt-5.4"},{"id":"gpt-5.4-mini"}]}"#
    XCTAssertEqual(ModelCatalogue.parse(preset: .openai, data: Data(json.utf8)), ["gpt-5.4", "gpt-5.4-mini"])
    let ant = #"{"data":[{"id":"claude-sonnet-5-5"},{"id":"claude-opus-5-5"}]}"#
    XCTAssertEqual(
      ModelCatalogue.parse(preset: .anthropic, data: Data(ant.utf8)),
      ["claude-opus-5-5", "claude-sonnet-5-5"])
  }

  func testLocalCatalogueAsksTheConfiguredBaseUrl() {
    XCTAssertEqual(
      ModelCatalogue.source(preset: .local, baseUrl: "", key: nil)?.url.absoluteString,
      "http://127.0.0.1:11434/v1/models")
    XCTAssertEqual(
      ModelCatalogue.source(preset: .local, baseUrl: "http://127.0.0.1:9999/v1/", key: nil)?.url
        .absoluteString,
      "http://127.0.0.1:9999/v1/models")
    XCTAssertNil(ModelCatalogue.source(preset: .local, baseUrl: "not a url", key: nil))
  }

  // MARK: — each provider's own response shape

  func testParseOpenRouterTakesTheIds() {
    let json = #"{"data":[{"id":"openai/gpt-5"},{"id":"anthropic/claude-sonnet-4.5"},{"id":"openai/gpt-5"}]}"#
    XCTAssertEqual(
      ModelCatalogue.parse(preset: .openrouter, data: Data(json.utf8)),
      ["anthropic/claude-sonnet-4.5", "openai/gpt-5"], "sorted and deduped")
  }

  func testParseGeminiStripsTheModelsPrefix() {
    let json = #"{"models":[{"name":"models/gemini-2.5-pro"},{"name":"models/gemini-2.5-flash"}]}"#
    XCTAssertEqual(
      ModelCatalogue.parse(preset: .gemini, data: Data(json.utf8)),
      ["gemini-2.5-flash", "gemini-2.5-pro"])
  }

  func testParseLocalReadsBothOpenAiAndOllamaShapes() {
    let openAi = #"{"data":[{"id":"qwen2.5:7b-instruct"},{"id":"llama3.2:3b"}]}"#
    XCTAssertEqual(
      ModelCatalogue.parse(preset: .local, data: Data(openAi.utf8)),
      ["llama3.2:3b", "qwen2.5:7b-instruct"])
    let tags = #"{"models":[{"name":"phi4:latest"}]}"#
    XCTAssertEqual(ModelCatalogue.parse(preset: .local, data: Data(tags.utf8)), ["phi4:latest"])
  }

  func testParseRejectsGarbageAndEmptyIds() {
    XCTAssertEqual(ModelCatalogue.parse(preset: .openrouter, data: Data("nope".utf8)), [])
    XCTAssertEqual(
      ModelCatalogue.parse(preset: .openrouter, data: Data(#"{"data":[{"id":""},{"id":"a"}]}"#.utf8)),
      ["a"])
  }

  // MARK: — the narrowing

  func testFilterPutsPrefixMatchesFirstThenSubstringMatches() {
    let all = ["openai/gpt-5", "anthropic/claude-sonnet-4.5", "google/gemini-2.5-pro", "gpt-5-mini"]
    XCTAssertEqual(
      ModelCatalogue.filter(all, query: "gpt"),
      ["gpt-5-mini", "openai/gpt-5"],
      "prefix beats substring; each in list order")
    XCTAssertEqual(ModelCatalogue.filter(all, query: "CLAUDE"), ["anthropic/claude-sonnet-4.5"])
    XCTAssertEqual(ModelCatalogue.filter(all, query: "  gpt "), ["gpt-5-mini", "openai/gpt-5"])
    XCTAssertEqual(ModelCatalogue.filter(all, query: "zzz"), [])
  }

  func testFilterEmptyQueryShowsTheHeadOfTheListAndTheLimitHolds() {
    let all = (1...100).map { "m/\($0)" }
    XCTAssertEqual(ModelCatalogue.filter(all, query: ""), Array(all.prefix(ModelCatalogue.maxSuggestions)))
    XCTAssertEqual(ModelCatalogue.filter(all, query: "m/", limit: 5).count, 5)
  }

  func testFallbackIsTheProvidersOwnDefaultModel() {
    for preset in ModelProviderPreset.allCases {
      XCTAssertEqual(ModelCatalogue.fallback(preset: preset), [preset.defaultModel])
    }
  }

  // MARK: — the combo box's data source

  @MainActor
  func testComboSourceFiltersAndCompletesInline() {
    let source = ModelComboSource(all: ["openai/gpt-5", "openai/gpt-5-mini", "anthropic/claude-sonnet-4.5"])
    let box = NSComboBox(frame: .zero)
    XCTAssertEqual(source.numberOfItems(in: box), 3)
    XCTAssertEqual(source.comboBox(box, objectValueForItemAt: 0) as? String, "openai/gpt-5")
    XCTAssertNil(source.comboBox(box, objectValueForItemAt: 9))

    source.update(query: "claude")
    XCTAssertEqual(source.numberOfItems(in: box), 1)
    XCTAssertEqual(source.comboBox(box, objectValueForItemAt: 0) as? String, "anthropic/claude-sonnet-4.5")
    XCTAssertEqual(
      source.comboBox(box, completedString: "anth"),
      "anthropic/claude-sonnet-4.5", "prefix completes to the whole id")
    XCTAssertNil(source.comboBox(box, completedString: ""))
    XCTAssertNil(
      source.comboBox(box, completedString: "anthropic/claude-sonnet-4.5"),
      "already a full match — nothing to add")
    XCTAssertEqual(source.comboBox(box, indexOfItemWithStringValue: "anthropic/claude-sonnet-4.5"), 0)
    XCTAssertEqual(source.comboBox(box, indexOfItemWithStringValue: "nope"), NSNotFound)
  }

  @MainActor
  func testComboSourceSwapsTheCatalogueKeepingTheTypedQuery() {
    let source = ModelComboSource(all: ["openai/gpt-5"])
    source.update(query: "gem")
    XCTAssertEqual(source.matches, [])
    source.setAll(["google/gemini-2.5-pro", "google/gemini-2.5-flash"], query: "gem")
    XCTAssertEqual(source.matches, ["google/gemini-2.5-pro", "google/gemini-2.5-flash"])
  }
}
