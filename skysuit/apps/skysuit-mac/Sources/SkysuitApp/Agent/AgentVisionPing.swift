import AppKit
import CoreGraphics
import Foundation
import ScreenCaptureKit

/// The optional VISION check in the establishment wizard: look at the
/// screen once, ask the draft's model what it sees, show the reply. It informs — it never
/// locks Activate (`AgentEstablishment`).
///
/// The request shapes and the JPEG encode are plain values so the tests drive them; the
/// capture is the same ScreenCaptureKit screenshot the WHAT I SEE panel takes
/// (`LiveScreenController`).
enum AgentVisionPing {
  static let prompt = "In one short sentence, what is on this screen?"

  /// The multimodal request for one screenshot — the same provider routes as
  /// `EchoModelPing.call`, with the JPEG attached as a data URL (OpenAI-compatible:
  /// local + OpenRouter + OpenAI), an `inline_data` part (Gemini) or a base64 image
  /// block (Anthropic). No tools, no loop.
  static func call(
    settings: ModelSettings, key: String?, imageJPEG: Data, prompt: String = prompt
  ) -> Result<EchoModelCall, EchoTestError> {
    let text = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !text.isEmpty else { return .failure(.message("Type a question about the screen.")) }
    guard !imageJPEG.isEmpty else { return .failure(.message("No screenshot to send.")) }
    let preset = settings.preset
    let trimmedKey = (key ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    if let kind = preset.apiKey, trimmedKey.isEmpty {
      return .failure(
        .message("\(preset.title) needs an API key — add the \(kind.title) in the API Keys pane."))
    }
    let base64 = imageJPEG.base64EncodedString()

    switch preset {
    case .local, .openrouter, .openai:
      let configured = settings.baseUrl.trimmingCharacters(in: .whitespacesAndNewlines)
      let baseRaw: String
      if preset == .local {
        baseRaw = configured.isEmpty ? preset.defaultBaseURL : configured
      } else if preset == .openai {
        baseRaw = EchoModelPing.openAIBase
      } else {
        baseRaw = EchoModelPing.openRouterBase
      }
      var base = baseRaw
      while base.hasSuffix("/") { base.removeLast() }
      guard let url = URL(string: base + "/chat/completions") else {
        return .failure(.message("Bad base URL — \(baseRaw)"))
      }
      var headers = ["Content-Type": "application/json"]
      if !trimmedKey.isEmpty { headers["Authorization"] = "Bearer \(trimmedKey)" }
      let payload: [String: Any] = [
        "model": settings.model,
        "messages": [
          [
            "role": "user",
            "content": [
              ["type": "text", "text": text],
              ["type": "image_url", "image_url": ["url": "data:image/jpeg;base64,\(base64)"]],
            ],
          ]
        ],
      ]
      guard let body = try? JSONSerialization.data(withJSONObject: payload) else {
        return .failure(.message("Could not encode the request."))
      }
      return .success(EchoModelCall(url: url, headers: headers, body: body, preset: preset))

    case .anthropic:
      guard let url = URL(string: EchoModelPing.anthropicBase + "/messages") else {
        return .failure(.message("Bad base URL — \(EchoModelPing.anthropicBase)"))
      }
      var headers = [
        "Content-Type": "application/json",
        "anthropic-version": EchoModelPing.anthropicVersion,
      ]
      if !trimmedKey.isEmpty { headers["x-api-key"] = trimmedKey }
      let payload: [String: Any] = [
        "model": settings.model,
        "max_tokens": 1024,
        "messages": [
          [
            "role": "user",
            "content": [
              [
                "type": "image",
                "source": ["type": "base64", "media_type": "image/jpeg", "data": base64],
              ],
              ["type": "text", "text": text],
            ],
          ]
        ],
      ]
      guard let body = try? JSONSerialization.data(withJSONObject: payload) else {
        return .failure(.message("Could not encode the request."))
      }
      return .success(EchoModelCall(url: url, headers: headers, body: body, preset: preset))

    case .gemini:
      let encoded =
        settings.model.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed)
        ?? settings.model
      guard let url = URL(string: "\(EchoModelPing.geminiBase)/models/\(encoded):generateContent")
      else {
        return .failure(.message("Bad model id — \(settings.model)"))
      }
      var headers = ["Content-Type": "application/json"]
      if !trimmedKey.isEmpty { headers["x-goog-api-key"] = trimmedKey }
      let payload: [String: Any] = [
        "contents": [
          [
            "role": "user",
            "parts": [
              ["text": text],
              ["inline_data": ["mime_type": "image/jpeg", "data": base64]],
            ],
          ]
        ]
      ]
      guard let body = try? JSONSerialization.data(withJSONObject: payload) else {
        return .failure(.message("Could not encode the request."))
      }
      return .success(EchoModelCall(url: url, headers: headers, body: body, preset: preset))
    }
  }

  /// Send the screenshot + question and hand the reply (or the named failure) back on main.
  /// The reply is read with the same `EchoModelPing.parse` as the text ping.
  static func send(
    imageJPEG: Data, settings: ModelSettings, key: String?,
    completion: @escaping (Result<String, EchoTestError>) -> Void
  ) {
    switch call(settings: settings, key: key, imageJPEG: imageJPEG) {
    case .failure(let error):
      DispatchQueue.main.async { completion(.failure(error)) }
    case .success(let call):
      var request = URLRequest(url: call.url)
      request.httpMethod = "POST"
      request.timeoutInterval = 60
      for (name, value) in call.headers { request.setValue(value, forHTTPHeaderField: name) }
      request.httpBody = call.body
      URLSession.shared.dataTask(with: request) { data, response, error in
        let result: Result<String, EchoTestError>
        if let error {
          result = .failure(.message("Network error — \(error.localizedDescription)"))
        } else if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
          let snippet = String(data: data ?? Data(), encoding: .utf8)?.prefix(300) ?? ""
          result = .failure(.message("HTTP \(http.statusCode) — \(snippet)"))
        } else {
          result = EchoModelPing.parse(preset: call.preset, data: data ?? Data())
        }
        DispatchQueue.main.async { completion(result) }
      }.resume()
    }
  }

  /// Scale a screenshot down so its long edge is at most `maxDimension` and encode it as
  /// JPEG — a full display frame as PNG is megabytes an endpoint does not need.
  static func encodeJPEG(_ image: CGImage, maxDimension: Int = 1024, quality: CGFloat = 0.72)
    -> Data?
  {
    let w = image.width
    let h = image.height
    guard w > 0, h > 0 else { return nil }
    let longest = max(w, h)
    let scale = longest > maxDimension ? CGFloat(maxDimension) / CGFloat(longest) : 1
    let outW = max(1, Int((CGFloat(w) * scale).rounded()))
    let outH = max(1, Int((CGFloat(h) * scale).rounded()))
    guard
      let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: outW, pixelsHigh: outH,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
      let ctx = NSGraphicsContext(bitmapImageRep: rep)
    else { return nil }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = ctx
    ctx.imageInterpolation = .high
    NSImage(cgImage: image, size: NSSize(width: w, height: h)).draw(
      in: NSRect(x: 0, y: 0, width: outW, height: outH),
      from: NSRect(x: 0, y: 0, width: w, height: h), operation: .copy, fraction: 1)
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .jpeg, properties: [.compressionFactor: quality])
  }
}

/// The screen half of the optional vision check: one screenshot of the main display via
/// ScreenCaptureKit, with the permission preflight its own named remedy.
enum AgentVisionCapture {
  /// `excluding` = window numbers left out of the shot.
  static func captureMainDisplay(excluding windowIDs: [Int] = []) async -> Result<CGImage, EchoTestError> {
    guard CGPreflightScreenCaptureAccess() else {
      return .failure(
        .message(
          "Screen recording permission is not granted — turn Skysuit on in Settings → Permissions (System Settings → Privacy & Security → Screen Recording), then try again."
        ))
    }
    guard #available(macOS 14.0, *) else {
      return .failure(.message("Screen capture needs macOS 14 or newer."))
    }
    do {
      let content = try await SCShareableContent.excludingDesktopWindows(
        false, onScreenWindowsOnly: true)
      guard
        let display = content.displays.first(where: { $0.displayID == CGMainDisplayID() })
          ?? content.displays.first
      else {
        return .failure(.message("ScreenCaptureKit returned no displays."))
      }
      let excluded = Set(windowIDs)
      let windows = content.windows.filter { excluded.contains(Int($0.windowID)) }
      let filter = SCContentFilter(display: display, excludingWindows: windows)
      let config = SCStreamConfiguration()
      config.width = display.width
      config.height = display.height
      config.showsCursor = false
      config.captureResolution = .best
      let image = try await SCScreenshotManager.captureImage(
        contentFilter: filter, configuration: config)
      return .success(image)
    } catch {
      return .failure(.message("Screen capture failed — \(error.localizedDescription)"))
    }
  }
}
