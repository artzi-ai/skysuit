import AppKit

/// THE WORKBAR'S RESOLVED LOOK: the spec's `style` override over the
/// skin's own `workbar` block over the app default. Colours stay hex strings here
/// (parsed at draw time) so the resolution is pure and testable.
///
/// Precedence: the skin's own `workbar` block < `workbar.json` style > the app default.
/// The app default is the mac menubar's own look: NO fill (the strip is transparent over
/// the desktop, the way the macOS menu bar is), WHITE template glyphs with a soft dark
/// shadow (the macOS menu bar draws its own white SF Symbols over the wallpaper), the
/// system font at 13 pt, and a height a little shorter than the system menu bar's. The
/// skin palette's `surface` / `ink` / `accent` do NOT paint the strip — only the skin's
/// own `workbar` block or the user's style override can set a colour (the suit
/// 2026-12-25T11:22Z: "the icons ... to resemble as much as possible the default macOS").
struct WorkbarTheme: Equatable {
  /// nil = no fill — the strip is transparent over the desktop, like the macOS menu bar
  var backgroundHex: String?
  var opacity: Double?
  /// nil = the macOS menu bar's white template ink
  var inkHex: String?
  /// nil = the ink at 55 % (the OFF state)
  var inkDimHex: String?
  /// nil = ON elements paint in ink (white); a style may give an accent instead
  var accentHex: String?
  /// nil = the default bar height (a little shorter than the menu bar — WorkbarLayout.defaultHeight)
  var height: Double?
  var fontSize: Double = 13
  var fontName: String?
  /// the hairline along the strip's bottom edge — OFF by default: the transparent strip
  /// follows the macOS menu bar, which draws no rule under itself (suit #11:13Z)
  var separator: Bool = false

  static let `default` = WorkbarTheme()

  /// The user override wins field by field over the skin's own `workbar` block.
  static func merge(override: WorkbarStyle?, skin: WorkbarStyle?) -> WorkbarStyle? {
    guard let skin else { return override }
    guard let override else { return skin }
    var out = skin
    if let value = override.background { out.background = value }
    if let value = override.opacity { out.opacity = value }
    if let value = override.ink { out.ink = value }
    if let value = override.inkDim { out.inkDim = value }
    if let value = override.accent { out.accent = value }
    if let value = override.height { out.height = value }
    if let value = override.fontSize { out.fontSize = value }
    if let value = override.font { out.font = value }
    if let value = override.separator { out.separator = value }
    return out
  }

  static func resolve(
    override: WorkbarStyle?, skin: WorkbarStyle? = nil, skinPalette: [String: String]?
  ) -> WorkbarTheme {
    let override = merge(override: override, skin: skin)
    func pick(_ value: String?) -> String? {
      guard let value, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
      return value
    }
    var theme = WorkbarTheme()
    // the strip's fill is an EXPLICIT style only (a skin's `workbar.background` or the
    // user's `style.background`) — the skin palette's `surface` is the suit's card colour,
    // and painting it behind the strip drew a flat black bar where the macOS menu bar is
    // transparent. With no style the strip has NO fill
    // at all — a clear window, the wallpaper showing through, like the macOS menu bar.
    theme.backgroundHex = pick(override?.background)
    theme.opacity = override?.opacity
    // the workbar follows the macOS menu bar: white template glyphs. The skin
    // palette's ink / ink-dim / accent are the SUIT's colours and do not paint the
    // strip (the accent-on-ON blue was the bar's last difference from the menu bar);
    // a skin's own `workbar` block or the user's style override can still set one.
    theme.inkHex = pick(override?.ink)
    theme.inkDimHex = pick(override?.inkDim)
    theme.accentHex = pick(override?.accent)
    if let height = override?.height, height > 0 { theme.height = height }
    if let size = override?.fontSize, size > 0 { theme.fontSize = size }
    theme.fontName = pick(override?.font)
    if let separator = override?.separator { theme.separator = separator }
    return theme
  }

  // MARK: colours

  private static func hexColor(_ hex: String?) -> NSColor? {
    guard let hex, !hex.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
    return SkinLook.color(hex, fallback: .clear)
  }

  var background: NSColor? {
    guard let c = WorkbarTheme.hexColor(backgroundHex) else { return nil }
    guard let opacity else { return c }
    return c.withAlphaComponent(c.alphaComponent * CGFloat(max(0, min(1, opacity))))
  }

  /// the macOS menu bar's template ink: white glyphs over the wallpaper
  var ink: NSColor { WorkbarTheme.hexColor(inkHex) ?? .white }
  /// OFF: the same ink dimmed (the glyph's own slash marks the off form too)
  var inkDim: NSColor { WorkbarTheme.hexColor(inkDimHex) ?? NSColor.white.withAlphaComponent(0.55) }
  var accent: NSColor? { WorkbarTheme.hexColor(accentHex) }

  /// the ink for a toggle in a state: ON paints in the accent when the theme knows
  /// one, a mixed toggle is a softer ON, OFF is the dim ink.
  func stateInk(_ state: WorkbarItemState) -> NSColor {
    if state.on { return accent ?? ink }
    if state.mixed { return (accent ?? ink).withAlphaComponent(0.72) }
    return inkDim
  }

  /// the lit dot beside an ON toggle: the theme's accent when it
  /// knows one, else the bar's own template ink — white like the glyph.
  func dotColor(_ state: WorkbarItemState) -> NSColor {
    let base = accent ?? ink
    return state.on ? base : base.withAlphaComponent(0.72)
  }

  func hoverFill() -> NSColor { ink.withAlphaComponent(0.16) }

  // MARK: font

  func font() -> NSFont {
    let size = CGFloat(fontSize)
    if let fontName, let custom = NSFont(name: fontName, size: size) { return custom }
    return NSFont.systemFont(ofSize: size)
  }
}
