import Foundation

/// ONE dropdown row of a workbar toggle (the computer-use toggle's Mouse / Keyboard).
struct WorkbarOption: Equatable {
  var id: String
  var label: String
  var icon: String?
  /// the action the row performs (default: `<the item's action>-<id>`)
  var action: String?
}

/// ONE element of the workbar.
///
///   kind   "text" (a literal line) · "icon" (a visual) · "toggle" (with an on/off state)
///          · "button" (click runs its action)
///   side   "left" | "right" — the edge it aligns to, like the macOS menu bar's two sides
///   action toggle: computer-use · computer-use-mouse · computer-use-keyboard · vision ·
///          mic · webcam
///          button: settings · chat
///   icon   SF Symbol name (a toggle with no icon uses the state-form symbol of its action)
///   text   the literal line for a `text` item
///   label  an optional label beside a toggle / button
///   options  dropdown rows for a toggle (computer use → Mouse · Keyboard)
struct WorkbarItem: Equatable {
  var id: String
  var kind: String
  var side: String
  var action: String?
  var icon: String?
  var text: String?
  var label: String?
  var tooltip: String?
  var options: [WorkbarOption]

  var onLeft: Bool { side == "left" }

  init(
    id: String, kind: String, side: String = "right", action: String? = nil, icon: String? = nil,
    text: String? = nil, label: String? = nil, tooltip: String? = nil,
    options: [WorkbarOption] = []
  ) {
    self.id = id
    self.kind = kind
    self.side = side
    self.action = action
    self.icon = icon
    self.text = text
    self.label = label
    self.tooltip = tooltip
    self.options = options
  }

  /// Forgiving decode from a workbar.json entry (nil = skip the row).
  init?(_ raw: [String: Any]) {
    guard let id = raw["id"] as? String, !id.isEmpty,
      let kind = raw["kind"] as? String, WorkbarSpec.kinds.contains(kind)
    else { return nil }
    let side = (raw["side"] as? String) == "left" ? "left" : "right"
    var options: [WorkbarOption] = []
    if let rawOptions = raw["options"] as? [[String: Any]] {
      for rawOption in rawOptions {
        guard let optId = rawOption["id"] as? String, !optId.isEmpty else { continue }
        options.append(
          WorkbarOption(
            id: optId,
            label: (rawOption["label"] as? String) ?? optId,
            icon: rawOption["icon"] as? String,
            action: rawOption["action"] as? String))
      }
    }
    self.init(
      id: id, kind: kind, side: side, action: raw["action"] as? String, icon: raw["icon"] as? String,
      text: raw["text"] as? String, label: raw["label"] as? String,
      tooltip: raw["tooltip"] as? String, options: options)
  }
}

/// THE WORKBAR STYLE: the user override block in workbar.json
/// (`"style": { … }`) and the shape of a skin's own `workbar` block. Every field is
/// optional — anything left unset falls back to the active skin's palette, then the
/// app default (no fill — transparent over the desktop like the macOS menu bar — +
/// the system label colour, 13 pt system font, a little shorter than the menu bar).
///
///   background  "#rrggbb" / "#rrggbbaa" — the bar's fill (unset: transparent, like the
///               macOS menu bar — the skin palette's `surface` does not fill it)
///   opacity     0…1 — scales the fill's alpha
///   ink · inkDim · accent  hex colours (unset: the skin's palette ink / ink-dim / accent,
///               else the system label colour — ON elements paint in accent when known)
///   height      the bar's height in points (unset: a little shorter than the menu bar)
///   fontSize    the label font size (default 13)
///   font        a font family name (default the system font)
///   separator   the hairline along the bottom (default false — the mac menu bar has none)
struct WorkbarStyle: Codable, Equatable {
  var background: String?
  var opacity: Double?
  var ink: String?
  var inkDim: String?
  var accent: String?
  var height: Double?
  var fontSize: Double?
  var font: String?
  var separator: Bool?

  init() {}

  /// Forgiving decode from a JSON object (nil when the object carries no known field).
  init?(_ raw: [String: Any]) {
    background = raw["background"] as? String
    opacity = (raw["opacity"] as? NSNumber)?.doubleValue
    ink = raw["ink"] as? String
    inkDim = raw["inkDim"] as? String
    accent = raw["accent"] as? String
    height = (raw["height"] as? NSNumber)?.doubleValue
    fontSize = (raw["fontSize"] as? NSNumber)?.doubleValue
    font = raw["font"] as? String
    separator = raw["separator"] as? Bool
    let anyField = background != nil || opacity != nil || ink != nil || inkDim != nil
      || accent != nil || height != nil || fontSize != nil || font != nil || separator != nil
    if !anyField { return nil }
  }

  func jsonObject() -> [String: Any] {
    var out: [String: Any] = [:]
    if let background { out["background"] = background }
    if let opacity { out["opacity"] = opacity }
    if let ink { out["ink"] = ink }
    if let inkDim { out["inkDim"] = inkDim }
    if let accent { out["accent"] = accent }
    if let height { out["height"] = height }
    if let fontSize { out["fontSize"] = fontSize }
    if let font { out["font"] = font }
    if let separator { out["separator"] = separator }
    return out
  }
}

/// The workbar's whole contents — `<data>/workbar.json`, like the phone's `screen.json` —
/// so the wearer and the agent can place elements on the bar without a rebuild.
/// Missing / unreadable file ⇒ the default four toggles.
struct WorkbarSpec: Equatable {
  var id: String
  var items: [WorkbarItem]
  var style: WorkbarStyle?
  /// The bar's window clamp: windows stop at the bar's bottom edge
  /// instead of sliding under it. On by default (`"clampWindows": false` turns it off).
  var clampWindows: Bool

  init(id: String, items: [WorkbarItem], style: WorkbarStyle? = nil, clampWindows: Bool = true) {
    self.id = id
    self.items = items
    self.style = style
    self.clampWindows = clampWindows
  }

  static let kinds: Set<String> = ["text", "icon", "toggle", "button"]
  static let fileName = "workbar.json"

  static func path(in dir: URL) -> URL { dir.appendingPathComponent(fileName) }

  /// Icon-only by default: the glyph is the element, the lit dot marks
  /// ON, and the tooltip says what it is. A wearer can still add a `label` to any
  /// item in workbar.json.
  static let defaultItems: [WorkbarItem] = [
    WorkbarItem(
      id: "computer-use", kind: "toggle", side: "right", action: "computer-use",
      tooltip: "Computer use — mouse + keyboard",
      options: [
        WorkbarOption(id: "mouse", label: "Mouse", icon: "computermouse", action: "computer-use-mouse"),
        WorkbarOption(
          id: "keyboard", label: "Keyboard", icon: "keyboard", action: "computer-use-keyboard"),
      ]),
    WorkbarItem(
      id: "vision", kind: "toggle", side: "right", action: "vision",
      tooltip: "Computer vision — what the agent sees"),
    WorkbarItem(
      id: "mic", kind: "toggle", side: "right", action: "mic",
      tooltip: "Mic — listening / muted"),
    WorkbarItem(
      id: "webcam", kind: "toggle", side: "right", action: "webcam",
      tooltip: "Webcam — camera on / off"),
    WorkbarItem(
      id: "speaking", kind: "toggle", side: "right", action: "speaking",
      tooltip: "Speaking — the agent's voice (mute the agent)"),
  ]

  static var `default`: WorkbarSpec { WorkbarSpec(id: "main", items: defaultItems) }

  /// The action a dropdown row performs (its own `action`, else `<item>-<option>`).
  static func optionAction(_ item: WorkbarItem, _ option: WorkbarOption) -> String {
    if let action = option.action, !action.isEmpty { return action }
    return "\(item.action ?? option.id)-\(option.id)"
  }

  static func read(in dir: URL) -> WorkbarSpec {
    guard let data = try? Data(contentsOf: path(in: dir)),
      let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
      let rawItems = obj["items"] as? [[String: Any]]
    else { return .default }
    let items = rawItems.compactMap { WorkbarItem($0) }
    if items.isEmpty { return .default }
    let style = (obj["style"] as? [String: Any]).flatMap { WorkbarStyle($0) }
    return WorkbarSpec(
      id: (obj["id"] as? String) ?? "main", items: items, style: style,
      clampWindows: (obj["clampWindows"] as? Bool) ?? true)
  }

  static func write(_ spec: WorkbarSpec, in dir: URL) {
    var body: [String: Any] = [
      "id": spec.id,
      "clampWindows": spec.clampWindows,
      "items": spec.items.map { item -> [String: Any] in
        var row: [String: Any] = ["id": item.id, "kind": item.kind, "side": item.side]
        if let action = item.action { row["action"] = action }
        if let icon = item.icon { row["icon"] = icon }
        if let text = item.text { row["text"] = text }
        if let label = item.label { row["label"] = label }
        if let tooltip = item.tooltip { row["tooltip"] = tooltip }
        if !item.options.isEmpty {
          row["options"] = item.options.map { opt -> [String: Any] in
            var o: [String: Any] = ["id": opt.id, "label": opt.label]
            if let icon = opt.icon { o["icon"] = icon }
            if let action = opt.action { o["action"] = action }
            return o
          }
        }
        return row
      },
    ]
    if let style = spec.style { body["style"] = style.jsonObject() }
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    if let data = try? JSONSerialization.data(withJSONObject: body, options: [.prettyPrinted, .sortedKeys]) {
      try? data.write(to: path(in: dir), options: .atomic)
    }
  }
}

/// What a workbar toggle shows: on (full ink) · mixed (partly on, e.g. only the mouse)
/// · off (dimmed).
struct WorkbarItemState: Equatable {
  var on: Bool
  var mixed: Bool = false
}
