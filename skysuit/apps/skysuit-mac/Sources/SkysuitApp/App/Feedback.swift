import Foundation

/// "Send feedback…" and "Report a bug…" — the two doors from the app to the people who
/// make it. Send POSTs straight from the app to our own artzi endpoint
/// (`https://skysuit.artzi.ai/api/feedback`, a route on the same skysuit-web service
/// that accepts the app's telemetry) — no mail client opens and no other host is
/// involved. The form asks for the sender's email
/// (required) and the app attaches the machine and agent facts itself.
enum FeedbackKind: String, CaseIterable {
  case feedback
  case bug

  var menuTitle: String {
    switch self {
    case .feedback: return "Send feedback…"
    case .bug: return "Report a bug…"
    }
  }

  var windowTitle: String {
    switch self {
    case .feedback: return "Send feedback"
    case .bug: return "Report a bug"
    }
  }

  var subject: String {
    switch self {
    case .feedback: return "Skysuit feedback"
    case .bug: return "Skysuit bug report"
    }
  }

  var lead: String {
    switch self {
    case .feedback:
      return "Tell us what you like, what is missing or what felt wrong. Send sends the message and the details below to us."
    case .bug:
      return "What happened, and what did you expect instead? Send sends the report and the details below to us."
    }
  }
}

/// What the app attaches to every report: the build, the machine, the agent.
struct FeedbackDiagnostics: Equatable {
  struct Agent: Equatable {
    var name: String
    var provider: String
    var model: String
  }

  var version: String
  var build: String
  var os: String
  var arch: String
  var machine: String
  var agent: Agent?

  /// One line: the app build and the machine it runs on.
  var line: String {
    "Skysuit \(version) (build \(build)) · macOS \(os) · \(arch) · \(machine)"
  }

  /// The agent the suit is running, when one is active.
  var agentLine: String? {
    guard let agent else { return nil }
    return "Agent \(agent.name) · \(agent.provider) · \(agent.model)"
  }

  /// What the form shows under "Attached:" — one fact per line.
  var text: String {
    [line, agentLine].compactMap { $0 }.joined(separator: "\n")
  }

  /// The diagnostics for THIS build and THIS Mac.
  static func current(
    version: String = BuildInfo.version,
    build: String = BuildInfo.build,
    os: String = ProcessInfo.processInfo.operatingSystemVersionString,
    arch: String = currentArch,
    machine: String = currentMachine,
    agent: Agent? = nil
  ) -> FeedbackDiagnostics {
    FeedbackDiagnostics(
      version: version, build: build, os: os, arch: arch, machine: machine, agent: agent)
  }

  static var currentArch: String {
    #if arch(arm64)
    return "arm64"
    #elseif arch(x86_64)
    return "x86_64"
    #else
    return "unknown"
    #endif
  }

  /// The Mac's model identifier (`sysctl hw.model`, e.g. MacBookPro18,3) — the "what kind
  /// of machine" half of a report.
  static var currentMachine: String {
    var size = 0
    guard sysctlbyname("hw.model", nil, &size, nil, 0) == 0, size > 0 else { return "unknown Mac" }
    var buffer = [CChar](repeating: 0, count: size)
    guard sysctlbyname("hw.model", &buffer, &size, nil, 0) == 0 else { return "unknown Mac" }
    let model = String(cString: buffer).trimmingCharacters(in: .whitespacesAndNewlines)
    return model.isEmpty ? "unknown Mac" : model
  }
}

/// The JSON body POSTed to `FeedbackClient.endpoint`.
struct FeedbackPayload: Codable, Equatable {
  struct App: Codable, Equatable {
    var version: String
    var build: String
    var os: String
    var arch: String
    var machine: String
  }

  struct Agent: Codable, Equatable {
    var name: String
    var provider: String
    var model: String
  }

  var v: Int = 1
  var kind: String
  var email: String
  var message: String
  var subject: String
  var page: String = "skysuit-mac"
  var app: App
  var agent: Agent?
  /// Up to three images — the opt-in screenshot and/or attached files.
  /// Omitted from the JSON when there are none.
  var images: [FeedbackImage]?
}

enum FeedbackClient {
  static let endpoint = URL(string: "https://skysuit.artzi.ai/api/feedback")!

  static let emailPattern = #"^[^\s@]+@[^\s@]+\.[^\s@]+$"#

  static func isValidEmail(_ raw: String) -> Bool {
    let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !s.isEmpty, s.count <= 320 else { return false }
    return s.range(of: emailPattern, options: .regularExpression) != nil
  }

  /// The payload for one report — nil when the email is not an address or nothing was
  /// typed (Send stays disabled on exactly these two tests).
  static func payload(
    kind: FeedbackKind,
    email: String,
    message: String,
    diagnostics: FeedbackDiagnostics,
    images: [FeedbackImage] = []
  ) -> FeedbackPayload? {
    let e = email.trimmingCharacters(in: .whitespacesAndNewlines)
    let m = message.trimmingCharacters(in: .whitespacesAndNewlines)
    guard isValidEmail(e), !m.isEmpty else { return nil }
    let capped = Array(images.prefix(FeedbackImageRules.maxCount))
    return FeedbackPayload(
      kind: kind.rawValue,
      email: e,
      message: m,
      subject: kind.subject,
      app: .init(
        version: diagnostics.version,
        build: diagnostics.build,
        os: diagnostics.os,
        arch: diagnostics.arch,
        machine: diagnostics.machine),
      agent: diagnostics.agent.map {
        .init(name: $0.name, provider: $0.provider, model: $0.model)
      },
      images: capped.isEmpty ? nil : capped)
  }

  enum SendError: Error, LocalizedError, Equatable {
    case network(String)
    case http(Int, String?)
    case badResponse

    var errorDescription: String? {
      switch self {
      case .network(let detail): return "Could not reach skysuit.artzi.ai (\(detail))."
      case .http(let code, let reason): return "The server answered \(code)\(reason.map { " — \($0)" } ?? "")."
      case .badResponse: return "The server answered something unexpected."
      }
    }
  }

  /// POST the payload; returns the server's report id on success.
  static func send(_ payload: FeedbackPayload, session: URLSession = .shared) async throws -> String {
    var request = URLRequest(url: endpoint)
    request.httpMethod = "POST"
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    request.httpBody = try JSONEncoder().encode(payload)
    request.timeoutInterval = 20

    let data: Data
    let response: URLResponse
    do {
      (data, response) = try await session.data(for: request)
    } catch {
      throw SendError.network(error.localizedDescription)
    }
    guard let http = response as? HTTPURLResponse else { throw SendError.badResponse }

    struct Reply: Decodable {
      var ok: Bool
      var id: String?
      var error: String?
    }
    let reply = try? JSONDecoder().decode(Reply.self, from: data)
    guard (200..<300).contains(http.statusCode), reply?.ok == true else {
      throw SendError.http(http.statusCode, reply?.error)
    }
    return reply?.id ?? ""
  }
}
