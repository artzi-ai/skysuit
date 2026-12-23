import AppKit

/// the menubar icon menu's HOVER PREVIEW.
///
/// The menu items that toggle an on-screen element carry a `MenuPreviewTarget` in their
/// `representedObject`. While the menu is open `AppController` turns the highlighted item
/// into `MenuPreviewBox`es and hands them to `MenuPreviewOverlay`, which draws:
///
///   - `.highlight` — the element is ON screen: a solid accent ring around its frame and a
///     "will hide" tag, so the user sees exactly what a click will switch off;
///   - `.ghost` — the element is OFF screen: a dashed, translucent outline and a "will
///     appear" tag where the element will appear.
///
/// This file is the pure half (targets, boxes, captions, geometry) — no windows — so the
/// mapping is testable; the drawing lives in `MenuPreviewOverlay.swift`.
enum MenuPreviewTarget: String, Equatable, CaseIterable {
  case agent
  case overlayDemo
  case drawingLayer
  case debugView
  case timings
  case cleanMode
  case avatar
  case disableSkysuit
  case agentView
  case webcam
  case webcamDepth
  case audioLayer
  case liveCaption
}

/// One on-screen element the menu can toggle: where it is, whether it is currently on, and
/// the label used in the preview's caption.
struct MenuPreviewElement: Equatable {
  let target: MenuPreviewTarget
  let title: String
  let frame: NSRect
  let isOn: Bool
}

/// One rectangle the overlay draws (already in the overlay view's coordinate space).
struct MenuPreviewBox: Equatable {
  enum Phase: String, Equatable {
    case highlight  // element is on screen: a click will hide it
    case ghost      // element is off screen: a click will show it
  }

  let target: MenuPreviewTarget
  let title: String
  let frame: NSRect
  let phase: Phase
}

enum MenuPreviewModel {
  /// Hovering a toggle reads the element's CURRENT state: on ⇒ highlight it (a click will
  /// hide it), off ⇒ ghost where it will appear.
  static func phase(isOn: Bool) -> MenuPreviewBox.Phase {
    isOn ? .highlight : .ghost
  }

  static func caption(title: String, phase: MenuPreviewBox.Phase) -> String {
    "\(title) — \(phase == .highlight ? "will hide" : "will appear")"
  }

  static func box(_ element: MenuPreviewElement) -> MenuPreviewBox {
    MenuPreviewBox(
      target: element.target, title: element.title, frame: element.frame,
      phase: phase(isOn: element.isOn))
  }

  /// The boxes to draw when `target` is the highlighted menu item.
  static func boxes(
    for target: MenuPreviewTarget, in elements: [MenuPreviewElement]
  ) -> [MenuPreviewBox] {
    switch target {
    case .cleanMode:
      // Clean view hides every visible panel but leaves the avatar alone.
      return elements.filter { $0.isOn && $0.target != .avatar && $0.target != .agent }.map(box)
    case .disableSkysuit:
      // Disabling the suit hides everything that is visible right now.
      return elements.filter(\.isOn).map(box)
    default:
      guard let element = elements.first(where: { $0.target == target }) else { return [] }
      return [box(element)]
    }
  }

  /// Where the caption pill sits for a box: above a highlighted element, below a ghost;
  /// always clamped inside `bounds` so a full-screen box (the drawing layer) keeps its tag
  /// on screen.
  static func captionOrigin(
    for frame: NSRect, phase: MenuPreviewBox.Phase, captionSize: NSSize, bounds: NSRect,
    margin: CGFloat = 8
  ) -> NSPoint {
    let w = captionSize.width
    let h = captionSize.height
    let minX = bounds.minX + margin
    let maxX = max(minX, bounds.maxX - w - margin)
    let minY = bounds.minY + margin
    let maxY = max(minY, bounds.maxY - h - margin)
    let x = min(max(frame.minX, minX), maxX)
    switch phase {
    case .highlight:
      let above = frame.maxY + margin
      if above <= maxY { return NSPoint(x: x, y: above) }
      // No room above (a full-screen element): tuck it inside the top-left corner.
      return NSPoint(x: x, y: min(max(frame.maxY - h - margin, minY), maxY))
    case .ghost:
      let below = frame.minY - margin - h
      if below >= minY { return NSPoint(x: x, y: below) }
      return NSPoint(x: x, y: min(max(frame.minY + margin, minY), maxY))
    }
  }
}
