import Foundation

/// The Welcome pane's honest readiness calls: what this Mac can actually do right now.
///
/// Everything here is pure — every fact (a key state, a probed port, a status feed) is passed in —
/// so the wording can be tested with no UI and no network. `LocalPortProbe` is the one probe:
/// a TCP connect, enough to tell "nothing is listening" from "something is".
enum WelcomeReadiness {
  /// One Welcome card: the status line, whether it is green, and the detail paragraph.
  struct Card: Equatable {
    var status: String
    var ok: Bool
    var detail: String
  }

  /// host:port out of an OpenAI-compatible base URL (e.g. http://127.0.0.1:11434/v1).
  static func hostPort(_ raw: String) -> (host: String, port: Int)? {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty,
      let comps = URLComponents(string: trimmed),
      let host = comps.host, !host.isEmpty
    else { return nil }
    let port = comps.port ?? (comps.scheme == "https" ? 443 : 80)
    return (host, port)
  }

  /// "127.0.0.1:11434" — the base URL's address, or the trimmed text when it cannot be parsed.
  static func address(_ raw: String) -> String {
    guard let hp = hostPort(raw) else { return raw.trimmingCharacters(in: .whitespacesAndNewlines) }
    return "\(hp.host):\(hp.port)"
  }

  // MARK: - API keys

  /// The API keys card. A cloud preset is green only when its own key is set; the Local preset
  /// needs no API key, BUT it needs a model server answering at its base URL — green only then.
  /// Never a bare "Local needs none" green on a Mac where nothing listens.
  static func keys(
    preset: ModelProviderPreset, keyState: ApiKeyState?, savedNames: [String], localEndpointAnswers: Bool,
    baseUrl: String
  ) -> Card {
    if let kind = preset.apiKey, let state = keyState {
      return Card(
        status: state.isSet ? "\(kind.title): \(state.badge.lowercased())" : "No \(kind.providerName) key yet",
        ok: state.isSet,
        detail: keysDetail)
    }
    let addr = address(baseUrl)
    let saved = savedNames.isEmpty ? "" : " (saved: \(savedNames.joined(separator: " + ")))"
    if preset == .local {
      if localEndpointAnswers {
        return Card(status: "Local model server answers — no cloud key needed", ok: true, detail: keysDetail)
      }
      return Card(
        status: "No model server at \(addr) — start Ollama, or add an OpenRouter / Gemini / OpenAI / Anthropic key\(saved)",
        ok: false,
        detail: keysDetail)
    }
    return Card(
      status: "No keys saved — \(preset.title) needs its key",
      ok: false,
      detail: keysDetail)
  }

  private static let keysDetail =
    "OpenRouter, Google Gemini, OpenAI and Anthropic Claude keys for the cloud model providers, kept in an owner-only file on this Mac. The Local preset needs no API key — it needs a model server (e.g. Ollama) answering at its base URL."

  // MARK: - Model

  /// The model card: its status is the configured preset + model; green only when that provider can work.
  static func model(settings: ModelSettings, keySet: Bool, localEndpointAnswers: Bool) -> Card {
    var detail = "Which model provider the built-in agent thinks with — a local endpoint, OpenRouter, Google Gemini, OpenAI or Anthropic Claude."
    let ok: Bool
    if settings.preset.apiKey != nil {
      ok = keySet
      if !keySet { detail = "The \(settings.preset.title) preset needs its key — add it in the API Keys pane." }
    } else {
      ok = localEndpointAnswers
      if !localEndpointAnswers {
        detail = "Nothing is listening at \(address(settings.baseUrl)) — The Local preset needs a model server (e.g. Ollama) there, or choose OpenRouter / Google Gemini / OpenAI / Anthropic Claude in this pane."
      }
    }
    return Card(status: settings.summary, ok: ok, detail: detail)
  }

  // MARK: - Audio (ASR)

  private static let audioDetail =
    "Voice to captions needs an ASR backend (whisper-cli with a model, or a WhisperLiveKit /v1/audio/transcriptions endpoint) plus the listener — the DMG ships neither; see GETTING-STARTED."

  /// The audio card: green only when the configured ASR backend can actually transcribe.
  /// A named setup problem is a red status; an endpoint that does not answer is red too.
  static func audio(asr: EchoAsrSettings, asrProblem: String?, endpointAnswers: Bool) -> Card {
    if let asrProblem {
      return Card(
        status: "No ASR configured — captions will not appear",
        ok: false,
        detail: "\(asrProblem)\n\(audioDetail)")
    }
    switch asr.engine {
    case "whisper-cli":
      return Card(status: "ASR ready — whisper-cli with its model", ok: true, detail: audioDetail)
    case "endpoint":
      let addr = address(asr.url ?? "")
      if endpointAnswers {
        return Card(status: "ASR endpoint answers — \(addr)", ok: true, detail: audioDetail)
      }
      return Card(
        status: "No ASR endpoint at \(addr) — nothing will transcribe", ok: false, detail: audioDetail)
    default:
      return Card(
        status: "Unknown ASR engine \"\(asr.engine)\" — captions will not appear", ok: false, detail: audioDetail)
    }
  }

  // MARK: - Agent

  private static let agentDetail =
    "The DMG ships the suit only: nothing reads your words and acts on them. The built-in agent runs from the source tree (`yarn turn \"…\"`) — see GETTING-STARTED."

  /// The agent card: green only when an agent host has written a turn to `<data>/status.json`.
  /// Without one the suit is running alone and the card says so plainly.
  static func agent(feed: AgentStatusFeed?) -> Card {
    if let feed {
      return Card(
        status: "Agent host ran a turn — \(feed.state)",
        ok: true,
        detail: "Last turn status written to \(AgentStatusFile.fileName) at \(feed.at).\n\(agentDetail)")
    }
    return Card(status: "No agent host — the suit is running alone", ok: false, detail: agentDetail)
  }
}

/// Is something accepting connections on host:port right now?
///
/// A non-blocking TCP connect with a short poll — never an HTTP request: enough to tell
/// "nothing is listening" from "something is". Localhost refusals return at once.
enum LocalPortProbe {
  static func isListening(host: String, port: Int, timeoutMs: Int = 250) -> Bool {
    guard port > 0, port <= 65535 else { return false }
    var hints = addrinfo()
    hints.ai_family = AF_UNSPEC
    hints.ai_socktype = SOCK_STREAM
    hints.ai_protocol = IPPROTO_TCP
    var res: UnsafeMutablePointer<addrinfo>?
    guard getaddrinfo(host, String(port), &hints, &res) == 0, let first = res else { return false }
    defer { freeaddrinfo(first) }
    var cur: UnsafeMutablePointer<addrinfo>? = first
    while let ai = cur {
      let fd = socket(ai.pointee.ai_family, ai.pointee.ai_socktype, ai.pointee.ai_protocol)
      if fd >= 0 {
        let flags = fcntl(fd, F_GETFL, 0)
        if flags >= 0 { _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK) }
        if connect(fd, ai.pointee.ai_addr, ai.pointee.ai_addrlen) == 0 {
          close(fd)
          return true
        }
        if errno == EINPROGRESS {
          var pfd = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
          if poll(&pfd, 1, Int32(timeoutMs)) == 1 {
            var err: Int32 = 0
            var len = socklen_t(MemoryLayout<Int32>.size)
            _ = getsockopt(fd, SOL_SOCKET, SO_ERROR, &err, &len)
            if err == 0 {
              close(fd)
              return true
            }
          }
        }
        close(fd)
      }
      cur = ai.pointee.ai_next
    }
    return false
  }
}
