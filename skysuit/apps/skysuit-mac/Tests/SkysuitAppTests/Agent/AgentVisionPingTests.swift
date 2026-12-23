import AppKit
import CoreGraphics
import XCTest
@testable import SkysuitApp

final class AgentVisionPingTests: XCTestCase {
  private let jpeg = Data([0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10, 0x4A, 0x46, 0x49, 0x46])

  private func body(_ call: EchoModelCall) throws -> [String: Any] {
    try XCTUnwrap(JSONSerialization.jsonObject(with: call.body) as? [String: Any])
  }

  // MARK: — request shapes

  func testLocalVisionCallAttachesTheJPEGAsADataURLBesideThePrompt() throws {
    let settings = ModelSettings(
      provider: "local", model: "qwen2.5-vl:7b", baseUrl: "http://127.0.0.1:11434/v1/")
    let call = try AgentVisionPing.call(settings: settings, key: nil, imageJPEG: jpeg).get()
    XCTAssertEqual(call.url.absoluteString, "http://127.0.0.1:11434/v1/chat/completions")
    XCTAssertEqual(call.headers["Content-Type"], "application/json")
    XCTAssertNil(call.headers["Authorization"])
    let body = try body(call)
    XCTAssertEqual(body["model"] as? String, "qwen2.5-vl:7b")
    XCTAssertNil(body["tools"], "the vision check sends no tools")
    let messages = try XCTUnwrap(body["messages"] as? [[String: Any]])
    XCTAssertEqual(messages.count, 1)
    XCTAssertEqual(messages.first?["role"] as? String, "user")
    let parts = try XCTUnwrap(messages.first?["content"] as? [[String: Any]])
    XCTAssertEqual(parts.count, 2)
    XCTAssertEqual(parts.first?["type"] as? String, "text")
    XCTAssertEqual(parts.first?["text"] as? String, AgentVisionPing.prompt)
    XCTAssertEqual(parts.last?["type"] as? String, "image_url")
    let image = try XCTUnwrap(parts.last?["image_url"] as? [String: Any])
    let url = try XCTUnwrap(image["url"] as? String)
    XCTAssertTrue(url.hasPrefix("data:image/jpeg;base64,"))
    let decoded = try XCTUnwrap(Data(base64Encoded: String(url.dropFirst("data:image/jpeg;base64,".count))))
    XCTAssertEqual(decoded, jpeg)
  }

  func testOpenRouterVisionCallUsesItsOwnBaseAndBearerHeader() throws {
    let settings = ModelSettings(provider: "openrouter", model: "openrouter/auto", baseUrl: "")
    let call = try AgentVisionPing.call(settings: settings, key: "sk-or-x", imageJPEG: jpeg).get()
    XCTAssertEqual(call.url.absoluteString, "https://openrouter.ai/api/v1/chat/completions")
    XCTAssertEqual(call.headers["Authorization"], "Bearer sk-or-x")
    let body = try body(call)
    XCTAssertEqual(body["model"] as? String, "openrouter/auto")
    XCTAssertNil(body["tools"])
  }

  func testGeminiVisionCallSendsAnInlineDataPart() throws {
    let settings = ModelSettings(provider: "gemini", model: "gemini-2.5-flash", baseUrl: "")
    let call = try AgentVisionPing.call(settings: settings, key: "g-key", imageJPEG: jpeg).get()
    XCTAssertEqual(
      call.url.absoluteString,
      "https://generativelanguage.googleapis.com/v1beta/models/gemini-2.5-flash:generateContent")
    XCTAssertEqual(call.headers["x-goog-api-key"], "g-key")
    XCTAssertNil(call.headers["Authorization"])
    let body = try body(call)
    XCTAssertNil(body["tools"])
    let contents = try XCTUnwrap(body["contents"] as? [[String: Any]])
    let parts = try XCTUnwrap(contents.first?["parts"] as? [[String: Any]])
    XCTAssertEqual(parts.count, 2)
    XCTAssertEqual(parts.first?["text"] as? String, AgentVisionPing.prompt)
    let inline = try XCTUnwrap(parts.last?["inline_data"] as? [String: Any])
    XCTAssertEqual(inline["mime_type"] as? String, "image/jpeg")
    XCTAssertEqual(inline["data"] as? String, jpeg.base64EncodedString())
  }

  func testOpenAIVisionCallIsTheOpenAIChatCompletionsEndpointWithABearerKey() throws {
    let settings = ModelSettings(provider: "openai", model: "gpt-5.4", baseUrl: "")
    let call = try AgentVisionPing.call(settings: settings, key: "sk-oai", imageJPEG: jpeg).get()
    XCTAssertEqual(call.url.absoluteString, "https://api.openai.com/v1/chat/completions")
    XCTAssertEqual(call.headers["Authorization"], "Bearer sk-oai")
    let body = try body(call)
    let messages = try XCTUnwrap(body["messages"] as? [[String: Any]])
    let parts = try XCTUnwrap(messages.first?["content"] as? [[String: Any]])
    XCTAssertEqual(parts.last?["type"] as? String, "image_url")
  }

  func testAnthropicVisionCallSendsABase64ImageBlock() throws {
    let settings = ModelSettings(provider: "anthropic", model: "claude-sonnet-5-5", baseUrl: "")
    let call = try AgentVisionPing.call(settings: settings, key: "sk-ant", imageJPEG: jpeg).get()
    XCTAssertEqual(call.url.absoluteString, "https://api.anthropic.com/v1/messages")
    XCTAssertEqual(call.headers["x-api-key"], "sk-ant")
    XCTAssertEqual(call.headers["anthropic-version"], "2023-06-01")
    XCTAssertNil(call.headers["Authorization"])
    let body = try body(call)
    XCTAssertNil(body["tools"])
    let messages = try XCTUnwrap(body["messages"] as? [[String: Any]])
    let parts = try XCTUnwrap(messages.first?["content"] as? [[String: Any]])
    XCTAssertEqual(parts.count, 2)
    XCTAssertEqual(parts.first?["type"] as? String, "image")
    let source = try XCTUnwrap(parts.first?["source"] as? [String: Any])
    XCTAssertEqual(source["type"] as? String, "base64")
    XCTAssertEqual(source["media_type"] as? String, "image/jpeg")
    XCTAssertEqual(source["data"] as? String, jpeg.base64EncodedString())
    XCTAssertEqual(parts.last?["type"] as? String, "text")
    XCTAssertEqual(parts.last?["text"] as? String, AgentVisionPing.prompt)
  }

  func testAKeyedProviderWithoutAKeyRefusesByName() {
    let settings = ModelSettings(provider: "openrouter", model: "openrouter/auto", baseUrl: "")
    switch AgentVisionPing.call(settings: settings, key: nil, imageJPEG: jpeg) {
    case .failure(let error):
      XCTAssertTrue(error.description.contains("API key"))
    case .success:
      XCTFail("openrouter without a key must refuse")
    }
  }

  func testAnEmptyScreenshotOrPromptRefuses() {
    let settings = ModelSettings(provider: "local", model: "qwen2.5-vl:7b", baseUrl: "")
    if case .failure(let error) = AgentVisionPing.call(settings: settings, key: nil, imageJPEG: Data()) {
      XCTAssertTrue(error.description.contains("No screenshot"))
    } else {
      XCTFail("an empty image must refuse")
    }
    if case .failure(let error) = AgentVisionPing.call(
      settings: settings, key: nil, imageJPEG: jpeg, prompt: "   ")
    {
      XCTAssertTrue(error.description.contains("question"))
    } else {
      XCTFail("an empty prompt must refuse")
    }
  }

  // MARK: — the reply parses with the same reader as the text ping

  func testVisionRepliesParseFromBothProviderShapes() throws {
    let openai = Data(#"{"choices":[{"message":{"content":"A terminal window on a dark desktop."}}]}"#.utf8)
    XCTAssertEqual(
      try EchoModelPing.parse(preset: .local, data: openai).get(),
      "A terminal window on a dark desktop.")
    let gemini = Data(
      #"{"candidates":[{"content":{"parts":[{"text":"A terminal window"},{"text":" on a dark desktop."}]}}]}"#.utf8)
    XCTAssertEqual(
      try EchoModelPing.parse(preset: .gemini, data: gemini).get(),
      "A terminal window on a dark desktop.")
  }

  // MARK: — JPEG encode (downscale cap)

  private func makeImage(width: Int, height: Int) -> CGImage? {
    let cs = CGColorSpaceCreateDeviceRGB()
    guard
      let ctx = CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
        space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else { return nil }
    ctx.setFillColor(red: 0.2, green: 0.4, blue: 0.8, alpha: 1)
    ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
    return ctx.makeImage()
  }

  func testEncodeJPEGDownscalesTheLongEdgeToTheCapAndStaysAJPEG() throws {
    let image = try XCTUnwrap(makeImage(width: 1600, height: 900))
    let data = try XCTUnwrap(AgentVisionPing.encodeJPEG(image, maxDimension: 512))
    XCTAssertEqual(Array(data.prefix(2)), [0xFF, 0xD8], "a JPEG SOI")
    let rep = try XCTUnwrap(NSBitmapImageRep(data: data))
    XCTAssertEqual(rep.pixelsWide, 512)
    XCTAssertEqual(rep.pixelsHigh, 288)
  }

  func testEncodeJPEGNeverUpscalesASmallFrame() throws {
    let image = try XCTUnwrap(makeImage(width: 300, height: 200))
    let data = try XCTUnwrap(AgentVisionPing.encodeJPEG(image, maxDimension: 1024))
    let rep = try XCTUnwrap(NSBitmapImageRep(data: data))
    XCTAssertEqual(rep.pixelsWide, 300)
    XCTAssertEqual(rep.pixelsHigh, 200)
  }
}
