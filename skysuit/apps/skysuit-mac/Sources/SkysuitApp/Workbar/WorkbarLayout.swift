import AppKit

/// The workbar's geometry: a full-width strip one menubar tall,
/// sitting directly under the macOS menu bar. Elements go to one of two groups —
/// the LEFT group hugs the left edge and the RIGHT group hugs the right edge, the
/// way the mac's own menu bar splits its two sides. Pure geometry so it is testable.
enum WorkbarLayout {
  static let edgeInset: CGFloat = 10
  static let itemGap: CGFloat = 2
  static let padH: CGFloat = 7
  static let iconSize: CGFloat = 18
  static let chevronWidth: CGFloat = 13
  static let chevronSize: CGFloat = 8
  /// the mock's proportions: a 27 pt hover pill inside the bar,
  /// a 6 pt lit dot beside the glyph marking ON.
  static let itemHeight: CGFloat = 27
  static let dotSize: CGFloat = 6
  static let dotGap: CGFloat = 5
  static let textGap: CGFloat = 4
  static let fontSize: CGFloat = 13

  static func font(_ theme: WorkbarTheme = .default) -> NSFont { theme.font() }

  static func textWidth(_ text: String, theme: WorkbarTheme = .default) -> CGFloat {
    ceil((text as NSString).size(withAttributes: [.font: font(theme)]).width)
  }

  /// The menu bar's height on a screen: frame minus visible frame (39 pt on the
  /// notched MacBook). Falls back to the safe-area top, then the classic 24 pt.
  static func menuBarHeight(for screen: NSScreen) -> CGFloat {
    menuBarHeight(frame: screen.frame, visibleFrame: screen.visibleFrame, safeTop: screen.safeAreaInsets.top)
  }

  static func menuBarHeight(frame: NSRect, visibleFrame: NSRect, safeTop: CGFloat) -> CGFloat {
    let fromFrame = frame.maxY - visibleFrame.maxY
    if fromFrame > 0 { return fromFrame }
    return safeTop > 0 ? safeTop : 24
  }

  /// The workbar's default height: the menu bar's height less a small inset —
  /// 32 pt on the 39 pt notched menu bar — never shorter than the item pill and its
  /// breathing room, and never taller than the menu bar itself.
  static let heightInset: CGFloat = 7

  static func defaultHeight(menuBarHeight: CGFloat) -> CGFloat {
    min(menuBarHeight, max(itemHeight + 5, menuBarHeight - heightInset))
  }

  /// The bar's frame for a screen: full screen width, `height` tall (default: slightly
  /// shorter than the menu bar — `defaultHeight`), its top edge on the menu bar's bottom edge.
  static func barFrame(for screen: NSScreen, height: CGFloat? = nil) -> NSRect {
    let menuBar = menuBarHeight(for: screen)
    return barFrame(
      frame: screen.frame, menuBarHeight: menuBar,
      height: height ?? defaultHeight(menuBarHeight: menuBar))
  }

  static func barFrame(frame: NSRect, menuBarHeight: CGFloat, height: CGFloat) -> NSRect {
    NSRect(x: frame.minX, y: frame.maxY - menuBarHeight - height, width: frame.width, height: height)
  }

  struct Placed {
    let item: WorkbarItem
    /// the whole click target (the bar's height)
    let rect: NSRect
    let iconRect: NSRect?
    let dotRect: NSRect?
    let textRect: NSRect?
    let chevronRect: NSRect?
  }

  private static func label(of item: WorkbarItem) -> String {
    let label = item.label ?? ""
    return label.isEmpty ? (item.kind == "text" ? (item.text ?? "") : "") : label
  }

  static func contentWidth(for item: WorkbarItem, theme: WorkbarTheme = .default) -> CGFloat {
    let label = label(of: item)
    switch item.kind {
    case "toggle":
      // icon + the ON dot (reserved so the bar keeps still when the state flips)
      // + an optional label + the dropdown chevron
      var w = padH + iconSize + dotGap + dotSize + padH
      if !label.isEmpty { w += textGap + textWidth(label, theme: theme) }
      if !item.options.isEmpty { w += chevronWidth }
      return ceil(w)
    case "button":
      var w = padH + padH
      if item.icon != nil {
        w += iconSize
        if !label.isEmpty { w += textGap }
      }
      if !label.isEmpty { w += textWidth(label, theme: theme) }
      return ceil(w)
    case "icon":
      return padH + iconSize + padH
    default:  // text
      return padH + textWidth(label, theme: theme) + padH
    }
  }

  /// Lay the spec across a bar `width` wide. The left group starts at the left edge;
  /// the right group ends at the right edge. Each group keeps the spec's order
  /// left to right. Returns the placed elements left to right.
  static func place(spec: WorkbarSpec, width: CGFloat, height: CGFloat, theme: WorkbarTheme = .default)
    -> [Placed]
  {
    let leftItems = spec.items.filter { $0.onLeft }
    let rightItems = spec.items.filter { !$0.onLeft }
    var out: [Placed] = []

    var x = edgeInset
    for item in leftItems {
      let w = contentWidth(for: item, theme: theme)
      out.append(placed(item, rect: NSRect(x: x, y: 0, width: w, height: height), height: height, theme: theme))
      x += w + itemGap
    }

    let widths = rightItems.map { contentWidth(for: $0, theme: theme) }
    let total = widths.reduce(0, +) + itemGap * CGFloat(max(0, widths.count - 1))
    x = max(edgeInset, width - edgeInset - total)
    for (item, w) in zip(rightItems, widths) {
      out.append(placed(item, rect: NSRect(x: x, y: 0, width: w, height: height), height: height, theme: theme))
      x += w + itemGap
    }
    return out
  }

  private static func placed(_ item: WorkbarItem, rect: NSRect, height: CGFloat, theme: WorkbarTheme)
    -> Placed
  {
    let iconY = (height - iconSize) / 2
    let label = label(of: item)

    switch item.kind {
    case "toggle":
      let iconRect: NSRect? = NSRect(x: rect.minX + padH, y: iconY, width: iconSize, height: iconSize)
      var textRect: NSRect?
      var cursor = rect.minX + padH + iconSize
      if !label.isEmpty {
        let w = textWidth(label, theme: theme)
        textRect = NSRect(x: cursor + textGap, y: 0, width: w, height: height)
        cursor += textGap + w
      }
      let dotRect = NSRect(
        x: cursor + dotGap, y: (height - dotSize) / 2, width: dotSize, height: dotSize)
      var chevronRect: NSRect?
      if !item.options.isEmpty {
        chevronRect = NSRect(x: rect.maxX - padH - chevronWidth, y: 0, width: chevronWidth, height: height)
      }
      return Placed(
        item: item, rect: rect, iconRect: iconRect, dotRect: dotRect, textRect: textRect,
        chevronRect: chevronRect)

    case "button":
      var iconRect: NSRect?
      var textRect: NSRect?
      var cursor = rect.minX + padH
      if item.icon != nil {
        iconRect = NSRect(x: cursor, y: iconY, width: iconSize, height: iconSize)
        cursor += iconSize + textGap
      }
      if !label.isEmpty {
        textRect = NSRect(x: cursor, y: 0, width: textWidth(label, theme: theme), height: height)
      }
      return Placed(
        item: item, rect: rect, iconRect: iconRect, dotRect: nil, textRect: textRect, chevronRect: nil)

    case "icon":
      let iconRect = NSRect(x: rect.minX + padH, y: iconY, width: iconSize, height: iconSize)
      return Placed(
        item: item, rect: rect, iconRect: iconRect, dotRect: nil, textRect: nil, chevronRect: nil)

    default:  // text
      let textRect = NSRect(
        x: rect.minX + padH, y: 0, width: textWidth(label, theme: theme), height: height)
      return Placed(
        item: item, rect: rect, iconRect: nil, dotRect: nil, textRect: textRect, chevronRect: nil)
    }
  }
}
