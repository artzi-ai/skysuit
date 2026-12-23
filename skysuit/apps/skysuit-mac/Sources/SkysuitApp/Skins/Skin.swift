import AppKit

struct SkinState: Codable {
  let look: [String: String]
}

struct SkinAction: Codable {
  let id: String
  let label: String
  let when: String?
  let run: String?
}

enum SkinParamValue: Codable, Equatable {
  case number(Double)
  case string(String)
  case bool(Bool)
  case null
  case list([SkinParamValue])
  case object([String: SkinParamValue])

  init(from decoder: Decoder) throws {
    let c = try decoder.singleValueContainer()
    if c.decodeNil() { self = .null; return }
    if let n = try? c.decode(Double.self) { self = .number(n); return }
    if let b = try? c.decode(Bool.self) { self = .bool(b); return }
    if let s = try? c.decode(String.self) { self = .string(s); return }
    if let l = try? c.decode([SkinParamValue].self) { self = .list(l); return }
    if let o = try? c.decode([String: SkinParamValue].self) { self = .object(o); return }
    self = .null
  }

  func encode(to encoder: Encoder) throws {
    var c = encoder.singleValueContainer()
    switch self {
    case .number(let n): try c.encode(n)
    case .string(let s): try c.encode(s)
    case .bool(let b): try c.encode(b)
    case .null: try c.encodeNil()
    case .list(let l): try c.encode(l)
    case .object(let o): try c.encode(o)
    }
  }

  var doubleValue: Double? {
    if case .number(let n) = self { return n }
    return nil
  }

  var stringValue: String? {
    if case .string(let s) = self { return s }
    return nil
  }
}

struct SkinBehaviour: Codable {
  let id: String
  let description: String
  let params: [String: SkinParamValue]?
}

struct SkinVoice: Codable, Equatable {
  let engine: String?
  let say: String?
  let rate: Double?
  let pitch: Double?
  let voice: String?
  let url: String?

  init(
    engine: String? = nil, say: String? = nil, rate: Double? = nil, pitch: Double? = nil,
    voice: String? = nil, url: String? = nil
  ) {
    self.engine = engine
    self.say = say
    self.rate = rate
    self.pitch = pitch
    self.voice = voice
    self.url = url
  }
}

enum SkinSlotWidth: Equatable {
  case points(Double)
  case notch
}

extension SkinSlotWidth: Codable {
  init(from decoder: Decoder) throws {
    let c = try decoder.singleValueContainer()
    if let s = try? c.decode(String.self) {
      guard s == "notch" else {
        throw DecodingError.dataCorruptedError(in: c, debugDescription: "slot.width must be a positive number or \"notch\"")
      }
      self = .notch
      return
    }
    let n = try c.decode(Double.self)
    guard n.isFinite, n > 0 else {
      throw DecodingError.dataCorruptedError(in: c, debugDescription: "slot.width must be a positive number or \"notch\"")
    }
    self = .points(n)
  }

  func encode(to encoder: Encoder) throws {
    var c = encoder.singleValueContainer()
    switch self {
    case .notch: try c.encode("notch")
    case .points(let n): try c.encode(n)
    }
  }
}

struct SkinSlot: Codable, Equatable {
  let width: SkinSlotWidth?
  let span: Double?

  init(width: SkinSlotWidth?, span: Double? = nil) {
    self.width = width
    self.span = span
  }
}

struct SkinFace: Codable, Equatable {
  let image: String
  let states: [String: String]?
  let idle: String?
  let idleSpan: Double?
  let expand: Bool?

  init(image: String, states: [String: String]? = nil, idle: String? = nil, idleSpan: Double? = nil, expand: Bool? = nil) {
    self.image = image
    self.states = states
    self.idle = idle
    self.idleSpan = idleSpan
    self.expand = expand
  }
}

struct SkinManifest: Codable {
  let id: String
  let name: String
  let version: String
  let description: String?
  let palette: [String: String]
  let states: [String: SkinState]?
  let actions: [SkinAction]?
  let behaviours: [SkinBehaviour]?
  let voice: SkinVoice?
  let slot: SkinSlot?
  let face: SkinFace?
  /// the skin's own workbar look — optional; the palette colours the
  /// bar when it is absent
  let workbar: WorkbarStyle?

  init(
    id: String, name: String, version: String, description: String?, palette: [String: String],
    states: [String: SkinState]?, actions: [SkinAction]?, behaviours: [SkinBehaviour]?,
    voice: SkinVoice?, slot: SkinSlot? = nil, face: SkinFace? = nil,
    workbar: WorkbarStyle? = nil
  ) {
    self.id = id
    self.name = name
    self.version = version
    self.description = description
    self.palette = palette
    self.states = states
    self.actions = actions
    self.behaviours = behaviours
    self.voice = voice
    self.slot = slot
    self.face = face
    self.workbar = workbar
  }

  func withFaceImage(_ path: String, faceStates: [String: String]? = nil, idle: String? = nil, idleSpan: Double? = nil, expand: Bool? = nil) -> SkinManifest {
    SkinManifest(
      id: id, name: name, version: version, description: description, palette: palette,
      states: states, actions: actions, behaviours: behaviours, voice: voice, slot: slot,
      face: SkinFace(image: path, states: faceStates, idle: idle, idleSpan: idleSpan, expand: expand),
      workbar: workbar)
  }
}

enum SkinError: Error, LocalizedError {
  case invalid(String)
  var errorDescription: String? {
    switch self {
    case .invalid(let message): return message
    }
  }
}

enum Skins {
  static func validate(_ skin: SkinManifest, source: String) throws -> SkinManifest {
    if skin.id.isEmpty { throw SkinError.invalid("\(source): missing id") }
    if skin.name.isEmpty { throw SkinError.invalid("\(source): missing name") }
    if skin.version.isEmpty { throw SkinError.invalid("\(source): missing version") }
    return skin
  }

  static func readSkin(dir: URL) throws -> SkinManifest {
    let file = dir.appendingPathComponent("skin.json")
    guard FileManager.default.fileExists(atPath: file.path) else {
      throw SkinError.invalid("\(dir.path): no skin.json")
    }
    let data = try Data(contentsOf: file)
    do {
      let skin = try validate(try JSONDecoder().decode(SkinManifest.self, from: data), source: file.path)
      if let face = skin.face, !face.image.hasPrefix("/") {
        let main = dir.appendingPathComponent(face.image).standardizedFileURL.path
        let idle = face.idle.map { dir.appendingPathComponent($0).standardizedFileURL.path }
        let states = face.states.map { m in
          m.mapValues { dir.appendingPathComponent($0).standardizedFileURL.path }
        }
        return skin.withFaceImage(main, faceStates: states, idle: idle, idleSpan: face.idleSpan, expand: face.expand)
      }
      return skin
    } catch let error as SkinError {
      throw error
    } catch {
      throw SkinError.invalid("\(file.path): \(error.localizedDescription)")
    }
  }

  static func loadDir(_ dir: URL, log: (String) -> Void = { _ in }) -> [String: SkinManifest] {
    var out: [String: SkinManifest] = [:]
    guard let entries = try? FileManager.default.contentsOfDirectory(
      at: dir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]
    ) else { return out }
    for entry in entries.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
      var isDir: ObjCBool = false
      guard FileManager.default.fileExists(atPath: entry.path, isDirectory: &isDir), isDir.boolValue else { continue }
      guard FileManager.default.fileExists(atPath: entry.appendingPathComponent("skin.json").path) else { continue }
      do {
        let skin = try readSkin(dir: entry)
        out[skin.id] = skin
      } catch {
        log("skin: \(error.localizedDescription)")
      }
    }
    return out
  }

  private static func mergeById<T>(_ base: [T], _ more: [T], id: (T) -> String) -> [T] {
    var out = base
    for item in more {
      if let i = out.firstIndex(where: { id($0) == id(item) }) {
        out[i] = item
      } else {
        out.append(item)
      }
    }
    return out
  }

  static func mix(_ base: SkinManifest, _ layers: [SkinManifest]) -> SkinManifest {
    guard !layers.isEmpty else { return base }
    var palette = base.palette
    var states: [String: SkinState] = base.states ?? [:]
    for layer in layers {
      for (k, v) in layer.palette { palette[k] = v }
      for (k, v) in layer.states ?? [:] {
        states[k] = SkinState(look: (states[k]?.look ?? [:]).merging(v.look) { _, new in new })
      }
    }
    let actions = mergeById(base.actions ?? [], layers.flatMap { $0.actions ?? [] }, id: { $0.id })
    let behaviours = mergeById(base.behaviours ?? [], layers.flatMap { $0.behaviours ?? [] }, id: { $0.id })
    let voice = layers.reversed().compactMap { $0.voice }.first ?? base.voice
    let slot = layers.reversed().compactMap { $0.slot }.first ?? base.slot
    let face = layers.reversed().compactMap { $0.face }.first ?? base.face
    return SkinManifest(
      id: ([base.id] + layers.map { $0.id }).joined(separator: "+"),
      name: "\(base.name) (mixed)",
      version: base.version,
      description: base.description,
      palette: palette,
      states: states.isEmpty ? nil : states,
      actions: actions.isEmpty ? nil : actions,
      behaviours: behaviours.isEmpty ? nil : behaviours,
      voice: voice,
      slot: slot,
      face: face
    )
  }

  static func parseMix(_ raw: String) -> [String] {
    raw.split(separator: "+").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
  }

  static func resolve(_ ids: [String], pool: [String: SkinManifest], log: (String) -> Void = { _ in }) -> SkinManifest? {
    let wanted = ids.isEmpty ? ["default"] : ids
    let missing = wanted.filter { pool[$0] == nil }
    if !missing.isEmpty {
      log("skin '\(missing.joined(separator: "+"))' is not available — installed: \(pool.keys.sorted().joined(separator: ", "))")
      if let fallback = pool["default"] { return fallback }
      return pool.keys.sorted().first.flatMap { pool[$0] }
    }
    guard let base = pool[wanted[0]] else { return nil }
    let layers = wanted.dropFirst().compactMap { pool[$0] }
    return mix(base, Array(layers))
  }
}

struct SkinLook {
  let id: String
  let name: String
  let palette: [String: String]
  let states: [String: SkinState]
  let behaviours: [SkinBehaviour]
  let slot: SkinSlot?
  let face: SkinFace?
  var faceExpands: Bool { face?.expand ?? true }

  init(skin: SkinManifest?) {
    self.id = skin?.id ?? "default"
    self.name = skin?.name ?? "Skysuit default"
    self.palette = skin?.palette ?? [
      "ink": "#f5f7fa",
      "ink-dim": "#9aa4b2",
      "accent": "#4da3ff",
      "accent-soft": "#4da3ff33",
      "surface": "#12151acc",
      "danger": "#ff5d5d",
    ]
    self.states = skin?.states ?? [:]
    self.behaviours = skin?.behaviours ?? []
    self.slot = skin?.slot
    self.face = skin?.face
  }

  func lookValue(_ token: String, in state: String) -> String? {
    states[state]?.look[token]
  }

  func behaviour(_ id: String) -> SkinBehaviour? {
    behaviours.first { $0.id == id }
  }

  func behaviourParam(_ id: String, _ key: String) -> Double? {
    behaviour(id)?.params?[key]?.doubleValue
  }

  static func color(_ hex: String, fallback: NSColor) -> NSColor {
    var s = hex.trimmingCharacters(in: .whitespacesAndNewlines)
    if s.hasPrefix("#") { s.removeFirst() }
    guard s.count == 6 || s.count == 8, let v = UInt64(s, radix: 16) else { return fallback }
    let r, g, b, a: CGFloat
    if s.count == 6 {
      r = CGFloat((v >> 16) & 0xff) / 255
      g = CGFloat((v >> 8) & 0xff) / 255
      b = CGFloat(v & 0xff) / 255
      a = 1
    } else {
      r = CGFloat((v >> 24) & 0xff) / 255
      g = CGFloat((v >> 16) & 0xff) / 255
      b = CGFloat((v >> 8) & 0xff) / 255
      a = CGFloat(v & 0xff) / 255
    }
    return NSColor(srgbRed: r, green: g, blue: b, alpha: a)
  }

  private func paletteColor(_ key: String) -> NSColor? {
    guard let hex = palette[key] else { return nil }
    return SkinLook.color(hex, fallback: NSColor.white)
  }

  var accent: NSColor { paletteColor("accent") ?? NSColor(srgbRed: 0.30, green: 0.64, blue: 1.0, alpha: 0.9) }
  var accentSoft: NSColor { paletteColor("accent-soft") ?? accent.withAlphaComponent(0.2) }
  var ink: NSColor { paletteColor("ink") ?? NSColor.white }
  var inkDim: NSColor { paletteColor("ink-dim") ?? ink.withAlphaComponent(0.7) }
  var surface: NSColor { paletteColor("surface") ?? NSColor(calibratedWhite: 0.08, alpha: 0.92) }
  var danger: NSColor { paletteColor("danger") ?? NSColor.systemRed }

  var mutedRing: NSColor {
    paletteColor("muted-ring")
      ?? NSColor(srgbRed: 0.62, green: 0.62, blue: 0.62, alpha: 1.0)
  }

  var sparkTokens: NSColor {
    paletteColor("spark-tokens")
      ?? NSColor(srgbRed: 1.0, green: 0.72, blue: 0.28, alpha: 1.0)
  }

  func ink(for state: String) -> NSColor {
    guard let token = states[state]?.look["ink"] else { return ink }
    if token.hasPrefix("var:") {
      let key = String(token.dropFirst(4))
      if let c = paletteColor(key) { return c }
      return ink
    }
    if token.hasPrefix("#") { return SkinLook.color(token, fallback: ink) }
    return ink
  }
}
