// skysuit-screen — the macOS half of the `screen-mac` ScreenDriver plugin.
//
// One small CLI, JSON on stdout:
//
//   displays                          the active displays (id · frame · scale · primary)
//   permissions                       { screenRecording, accessibility } (preflight, never prompts)
//   screenshot [id] [--out <png>]     a ScreenCaptureKit frame of one display → PNG
//   ax-tree [--limit N] [--depth D]   the frontmost app's accessibility tree (AXUIElement)
//   windows                           the on-screen normal app windows + the visible screen frame
//   place --id ID --x N --y N --w N --h N
//                                     set one window's frame directly (AX position/size — no drag)
//   click --x N --y N [--button] [--modifiers ctrl,shift,cmd,opt]
//                                     a CGEvent click at a screen point (needs Accessibility)
//   drag --x1 N --y1 N --x2 N --y2 N [--steps N] [--duration MS] [--button left|right]
//                                     a CGEvent press → interpolated drag → release between
//                                     two screen points (needs Accessibility; holds a
//                                     slider, the resize grip, a window edge)
//   key <combo>                       a CGEvent chord like cmd+shift+4 (needs Accessibility)
//   type <text>                       CGEvent text input (needs Accessibility)
//
// Every refusal is a NAMED JSON error + exit 2 — never an empty success. The two
// TCC permissions (Screen Recording for the frame, Accessibility for the tree and
// for input) are checked before the call and reported with their remedy.
//
// Build: swiftc -O -parse-as-library skysuit-screen.swift -o bin/skysuit-screen

import AppKit
import ApplicationServices
import CoreGraphics
import Foundation
import ImageIO
import ScreenCaptureKit
import UniformTypeIdentifiers

struct ScreenError: Error {
  let code: String  // permission | failed | usage
  let message: String
  let remedy: String?
}

func fail(_ e: ScreenError) -> Never {
  var obj: [String: Any] = ["error": e.code, "message": e.message]
  if let remedy = e.remedy { obj["remedy"] = remedy }
  if let data = try? JSONSerialization.data(withJSONObject: obj, options: []),
    let s = String(data: data, encoding: .utf8)
  {
    print(s)
  } else {
    print("{\"error\":\"failed\",\"message\":\"unserialisable error\"}")
  }
  exit(2)
}

let SCREEN_REMEDY =
  "System Settings → Privacy & Security → Screen Recording → enable the app that runs Skysuit (node / the app), then quit and relaunch it"
let AX_REMEDY =
  "System Settings → Privacy & Security → Accessibility → enable the app that runs Skysuit (node / the app), then quit and relaunch it"

func emit(_ obj: Any) -> Never {
  if let data = try? JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys]),
    let s = String(data: data, encoding: .utf8)
  {
    print(s)
  } else {
    print("{\"error\":\"failed\",\"message\":\"unserialisable result\"}")
    exit(2)
  }
  exit(0)
}

// MARK: - displays

func displays() -> [[String: Any]] {
  var count: UInt32 = 0
  CGGetActiveDisplayList(0, nil, &count)
  var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
  CGGetActiveDisplayList(count, &ids, &count)
  var out: [[String: Any]] = []
  for id in ids {
    let b = CGDisplayBounds(id)
    let pxW = CGDisplayPixelsWide(id)
    let scale = b.width > 0 ? (Double(pxW) / Double(b.width)) : 1.0
    out.append([
      "id": String(id),
      "frame": [
        "x": Double(b.origin.x), "y": Double(b.origin.y),
        "width": Double(b.width), "height": Double(b.height),
      ],
      "pixels": [pxW, CGDisplayPixelsHigh(id)],
      "scale": scale,
      "primary": CGDisplayIsMain(id) != 0,
    ])
  }
  return out
}

// MARK: - screenshot (ScreenCaptureKit)

func screenshot(displayId: String?, out: String) async throws -> [String: Any] {
  if !CGPreflightScreenCaptureAccess() {
    throw ScreenError(code: "permission", message: "screen recording permission is not granted", remedy: SCREEN_REMEDY)
  }
  // ONE capture at a time, across processes: two SCScreenshotManager captures started
  // in the same instant deadlock each other (measured: a recorder frame and
  // the agent's screen.screenshot both timed out at 30 s; each alone is ~200 ms). A
  // lock file beside the output queues the second call instead of racing it.
  let lockPath = URL(fileURLWithPath: out).deletingLastPathComponent()
    .appendingPathComponent(".screenshot.lock").path
  let lockFD = open(lockPath, O_CREAT | O_RDWR, 0o644)
  if lockFD >= 0 { _ = flock(lockFD, LOCK_EX) }
  defer {
    if lockFD >= 0 {
      _ = flock(lockFD, LOCK_UN)
      close(lockFD)
    }
  }
  let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
  guard !content.displays.isEmpty else {
    throw ScreenError(code: "failed", message: "ScreenCaptureKit returned no displays", remedy: nil)
  }
  let target = displayId.flatMap { want in content.displays.first { String($0.displayID) == want } } ?? content.displays.first!
  let filter = SCContentFilter(display: target, excludingWindows: [])
  let config = SCStreamConfiguration()
  config.width = target.width
  config.height = target.height
  config.showsCursor = true
  config.captureResolution = .best
  let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
  let url = URL(fileURLWithPath: out)
  guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
    throw ScreenError(code: "failed", message: "cannot create PNG at \(out)", remedy: nil)
  }
  CGImageDestinationAddImage(dest, image, nil)
  guard CGImageDestinationFinalize(dest) else {
    throw ScreenError(code: "failed", message: "cannot write PNG at \(out)", remedy: nil)
  }
  let bounds = CGDisplayBounds(CGDirectDisplayID(target.displayID))
  let scale = bounds.width > 0 ? (Double(image.width) / Double(bounds.width)) : 1.0
  return [
    "displayId": String(target.displayID),
    "width": image.width,
    "height": image.height,
    "scale": scale,
    "takenAt": ISO8601DateFormatter().string(from: Date()),
    "out": out,
  ]
}

// MARK: - accessibility tree

func attr(_ el: AXUIElement, _ name: String) -> AnyObject? {
  var value: CFTypeRef?
  let err = AXUIElementCopyAttributeValue(el, name as CFString, &value)
  return err == .success ? value : nil
}

func stringAttr(_ el: AXUIElement, _ name: String) -> String? {
  guard let v = attr(el, name) else { return nil }
  if let s = v as? String { return s }
  if let n = v as? NSNumber { return n.stringValue }
  return nil
}

func frameOf(_ el: AXUIElement) -> [String: Double]? {
  guard let posV = attr(el, kAXPositionAttribute), let sizeV = attr(el, kAXSizeAttribute) else { return nil }
  guard CFGetTypeID(posV) == AXValueGetTypeID(), CFGetTypeID(sizeV) == AXValueGetTypeID() else { return nil }
  var pt = CGPoint.zero
  var sz = CGSize.zero
  let posOk = AXValueGetValue(posV as! AXValue, .cgPoint, &pt)
  let sizeOk = AXValueGetValue(sizeV as! AXValue, .cgSize, &sz)
  guard posOk && sizeOk else { return nil }
  return ["x": Double(pt.x), "y": Double(pt.y), "width": Double(sz.width), "height": Double(sz.height)]
}

func clip(_ s: String, _ max: Int = 200) -> String {
  return s.count <= max ? s : String(s.prefix(max)) + "…"
}

func walk(_ el: AXUIElement, depth: Int, maxDepth: Int, budget: inout Int, out: inout [[String: Any]]) -> [String: Any]? {
  if budget <= 0 { return nil }
  budget -= 1
  let role = stringAttr(el, kAXRoleAttribute) ?? "?"
  var node: [String: Any] = ["role": role]
  if let t = stringAttr(el, kAXTitleAttribute), !t.isEmpty { node["title"] = clip(t) }
  if let d = stringAttr(el, kAXDescriptionAttribute), !d.isEmpty { node["description"] = clip(d) }
  if let v = stringAttr(el, kAXValueAttribute), !v.isEmpty { node["value"] = clip(v) }
  if let id = stringAttr(el, kAXIdentifierAttribute), !id.isEmpty { node["identifier"] = clip(id, 120) }
  if let f = frameOf(el) { node["frame"] = f }
  out.append([:])  // reserve the slot so children can be attached by index
  let slot = out.count - 1
  if depth < maxDepth && budget > 0 {
    let children = attr(el, kAXChildrenAttribute) as? [AXUIElement] ?? []
    var kids: [[String: Any]] = []
    for child in children {
      if budget <= 0 { break }
      var ignored: [[String: Any]] = []
      if let kid = walk(child, depth: depth + 1, maxDepth: maxDepth, budget: &budget, out: &ignored) {
        kids.append(kid)
      }
    }
    if !kids.isEmpty { node["children"] = kids }
  }
  out[slot] = node
  return node
}

func axTree(limit: Int, depth: Int) throws -> [String: Any] {
  if !AXIsProcessTrusted() {
    throw ScreenError(code: "permission", message: "accessibility permission is not granted", remedy: AX_REMEDY)
  }
  let front = NSWorkspace.shared.frontmostApplication
  var appName = front?.localizedName ?? "?"
  var pid = front?.processIdentifier ?? 0
  var root: AXUIElement
  if let f = front {
    root = AXUIElementCreateApplication(f.processIdentifier)
  } else {
    let sys = AXUIElementCreateSystemWide()
    guard let appV = attr(sys, kAXFocusedApplicationAttribute) else {
      throw ScreenError(code: "failed", message: "no frontmost application", remedy: nil)
    }
    root = appV as! AXUIElement
    pid = 0
  }
  var budget = limit
  var ignored: [[String: Any]] = []
  guard let tree = walk(root, depth: 0, maxDepth: depth, budget: &budget, out: &ignored) else {
    throw ScreenError(code: "failed", message: "empty accessibility tree", remedy: nil)
  }
  let count = limit - budget
  return [
    "app": ["name": appName, "pid": pid],
    "tree": tree,
    "count": count,
    "truncated": budget <= 0,
    "limit": limit,
    "depth": depth,
  ]
}

// MARK: - windows (list · place — AX position/size)

/// The usable area of the active screen (NSScreen.visibleFrame: menu bar + Dock excluded)
/// in the global top-left AX coordinate space every window frame is reported in.
func visibleScreenFrame() -> [String: Double] {
  let screens = NSScreen.screens
  guard let screen = NSScreen.main ?? screens.first else { return ["x": 0, "y": 0, "width": 0, "height": 0] }
  let primaryH = screens.first?.frame.height ?? screen.frame.height
  let vf = screen.visibleFrame
  return [
    "x": Double(vf.origin.x),
    "y": Double(primaryH - (vf.origin.y + vf.height)),
    "width": Double(vf.width),
    "height": Double(vf.height),
  ]
}

/// The on-screen normal application windows, front to back (CGWindowListCopyWindowInfo):
/// layer 0 only, opaque, at least 80 pt each way, never the suit's own panels.
func windowList() -> [[String: Any]] {
  let opts: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
  guard let raw = CGWindowListCopyWindowInfo(opts, kCGNullWindowID) as? [[String: Any]] else { return [] }
  let frontPid = NSWorkspace.shared.frontmostApplication?.processIdentifier
  var out: [[String: Any]] = []
  var frontMarked = false
  for w in raw {
    let layer = (w[kCGWindowLayer as String] as? NSNumber)?.intValue ?? -1
    if layer != 0 { continue }
    let alpha = (w[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1
    if alpha <= 0.05 { continue }
    let owner = (w[kCGWindowOwnerName as String] as? String) ?? ""
    if owner == "Skysuit" || owner == "skysuit-screen" { continue }
    guard let b = w[kCGWindowBounds as String] as? [String: Any] else { continue }
    let x = (b["X"] as? NSNumber)?.doubleValue ?? 0
    let y = (b["Y"] as? NSNumber)?.doubleValue ?? 0
    let width = (b["Width"] as? NSNumber)?.doubleValue ?? 0
    let height = (b["Height"] as? NSNumber)?.doubleValue ?? 0
    if width < 80 || height < 80 { continue }
    guard
      let number = (w[kCGWindowNumber as String] as? NSNumber)?.intValue,
      let pid = (w[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value
    else { continue }
    var row: [String: Any] = [
      "id": String(number),
      "app": owner,
      "title": (w[kCGWindowName as String] as? String) ?? "",
      "pid": Int(pid),
      "frame": ["x": x, "y": y, "width": width, "height": height],
    ]
    if !frontMarked && pid == frontPid {
      row["front"] = true
      frontMarked = true
    }
    out.append(row)
  }
  return out
}

func windowsCommand() -> [String: Any] {
  var out: [String: Any] = ["visible": visibleScreenFrame(), "windows": windowList()]
  if let f = NSWorkspace.shared.frontmostApplication?.localizedName { out["frontmost"] = f }
  return out
}

/// The AX window element behind a CG window row: its pid's AX windows, best by frame distance
/// (a title match beats the frame score).
func axWindow(for row: [String: Any]) -> AXUIElement? {
  guard let pid = (row["pid"] as? NSNumber)?.int32Value else { return nil }
  let wins = (attr(AXUIElementCreateApplication(pid), kAXWindowsAttribute) as? [AXUIElement]) ?? []
  if wins.isEmpty { return nil }
  let want = row["frame"] as? [String: Double] ?? [:]
  let wantTitle = (row["title"] as? String) ?? ""
  var best: (AXUIElement, Double)?
  for w in wins {
    var score = 100_000.0
    if let f = frameOf(w), !want.isEmpty {
      score = abs((f["x"] ?? 0) - (want["x"] ?? 0)) + abs((f["y"] ?? 0) - (want["y"] ?? 0))
        + abs((f["width"] ?? 0) - (want["width"] ?? 0)) + abs((f["height"] ?? 0) - (want["height"] ?? 0))
    }
    if !wantTitle.isEmpty, (stringAttr(w, kAXTitleAttribute) ?? "") == wantTitle { score -= 50_000 }
    if best == nil || score < best!.1 { best = (w, score) }
  }
  return best?.0
}

func placeWindow(id: String, rect: [String: Double]) throws -> [String: Any] {
  if !AXIsProcessTrusted() {
    throw ScreenError(code: "permission", message: "accessibility permission is not granted", remedy: AX_REMEDY)
  }
  guard let row = windowList().first(where: { ($0["id"] as? String) == id }) else {
    throw ScreenError(code: "failed", message: "window \(id) is not an on-screen window — list the windows again", remedy: nil)
  }
  guard let win = axWindow(for: row) else {
    throw ScreenError(code: "failed", message: "window \(id) (\(row["app"] ?? "?")) has no accessibility window — it cannot be placed directly", remedy: nil)
  }
  let rx = rect["x"] ?? 0
  let ry = rect["y"] ?? 0
  let rw = rect["width"] ?? 0
  let rh = rect["height"] ?? 0
  var pt = CGPoint(x: rx, y: ry)
  var sz = CGSize(width: rw, height: rh)
  // position → size, twice: a window clamped to its minimum size (or a grow that pushes
  // the window back inside the screen) must be re-placed before its frame is read back.
  var lastErr: AXError = .success
  for _ in 0..<2 {
    if let pv = AXValueCreate(.cgPoint, &pt) {
      lastErr = AXUIElementSetAttributeValue(win, kAXPositionAttribute as CFString, pv)
      if lastErr != .success { break }
    }
    if let sv = AXValueCreate(.cgSize, &sz) {
      lastErr = AXUIElementSetAttributeValue(win, kAXSizeAttribute as CFString, sv)
      if lastErr != .success { break }
    }
  }
  if lastErr != .success {
    throw ScreenError(code: "failed", message: "AX could not place window \(id): AXError \(lastErr.rawValue)", remedy: nil)
  }
  let actual = frameOf(win) ?? ["x": 0, "y": 0, "width": 0, "height": 0]
  let matched =
    abs((actual["x"] ?? 0) - rx) <= 2 && abs((actual["y"] ?? 0) - ry) <= 2
    && abs((actual["width"] ?? 0) - rw) <= 2 && abs((actual["height"] ?? 0) - rh) <= 2
  return [
    "id": id,
    "app": row["app"] ?? "",
    "title": row["title"] ?? "",
    "requested": ["x": rx, "y": ry, "width": rw, "height": rh],
    "actual": actual,
    "matched": matched,
  ]
}

// MARK: - input (CGEvent)

func requireAccessibility() throws {
  if !AXIsProcessTrusted() {
    throw ScreenError(code: "permission", message: "accessibility permission is not granted", remedy: AX_REMEDY)
  }
}

let keyCodes: [String: CGKeyCode] = [
  "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9,
  "b": 11, "q": 12, "w": 13, "e": 14, "r": 15, "y": 16, "t": 17,
  "1": 18, "2": 19, "3": 20, "4": 21, "6": 22, "5": 23, "=": 24, "9": 25, "7": 26,
  "-": 27, "8": 28, "0": 29, "]": 30, "o": 31, "u": 32, "[": 33, "i": 34, "p": 35,
  "return": 36, "enter": 36, "l": 37, "j": 38, "'": 39, "k": 40, ";": 41, "\\": 42,
  ",": 43, "/": 44, "n": 45, "m": 46, ".": 47, "tab": 48, "space": 49, "`": 50,
  "delete": 51, "backspace": 51, "escape": 53, "esc": 53,
  "left": 123, "right": 124, "down": 125, "up": 126,
  "home": 115, "end": 119, "pageup": 116, "pagedown": 121, "forwarddelete": 117,
]

func key(_ combo: String) throws {
  try requireAccessibility()
  var flags: CGEventFlags = []
  var codeString = ""
  for raw in combo.lowercased().split(separator: "+") {
    let t = String(raw).trimmingCharacters(in: .whitespaces)
    if ["cmd", "command", "⌘"].contains(t) { flags.insert(.maskCommand) }
    else if t == "shift" { flags.insert(.maskShift) }
    else if ["alt", "option", "opt"].contains(t) { flags.insert(.maskAlternate) }
    else if ["ctrl", "control"].contains(t) { flags.insert(.maskControl) }
    else { codeString = t }
  }
  guard let code = keyCodes[codeString] else {
    throw ScreenError(code: "usage", message: "unknown key '\(codeString)' in combo '\(combo)'", remedy: nil)
  }
  let src = CGEventSource(stateID: .hidSystemState)
  // A flags bit alone on the key event does not carry the shift into a guest
  // view (measured on VirtualBuddy: shift+; arrived as ';'): a modifier is a
  // flagsChanged event, so post shift as one around the chord.
  let shiftDown = CGEvent(keyboardEventSource: src, virtualKey: 56, keyDown: true)
  shiftDown?.type = .flagsChanged
  shiftDown?.flags = .maskShift
  if flags.contains(.maskShift) {
    shiftDown?.post(tap: .cghidEventTap)
    usleep(30_000)
  }
  let down = CGEvent(keyboardEventSource: src, virtualKey: code, keyDown: true)
  down?.flags = flags
  down?.post(tap: .cghidEventTap)
  // A down+up posted in the same instant can be coalesced away by a guest
  // view (measured on VirtualBuddy's VZVirtualMachineView: more than half of
  // the keys went missing when the pair had no gap). Hold the key briefly.
  usleep(80_000)
  let up = CGEvent(keyboardEventSource: src, virtualKey: code, keyDown: false)
  up?.flags = flags
  up?.post(tap: .cghidEventTap)
  if flags.contains(.maskShift) {
    usleep(30_000)
    let shiftUp = CGEvent(keyboardEventSource: src, virtualKey: 56, keyDown: false)
    shiftUp?.type = .flagsChanged
    shiftUp?.flags = []
    shiftUp?.post(tap: .cghidEventTap)
  }
}


/// Printable US-layout characters → (virtual key code, needs shift) for `typeText`.
/// A keyboardSetUnicodeString event is dropped by a guest view (VirtualBuddy's
/// VZVirtualMachineView): `act type "date"` typed nothing into the guest Terminal
/// (measured), while per-character keyDown/keyUp pairs (held 80 ms, like
/// `key`) land. Anything not mapped here falls back to the unicode chunk.
let textKeyMap: [Character: (CGKeyCode, Bool)] = {
  var map: [Character: (CGKeyCode, Bool)] = [:]
  let unshifted: [(Character, CGKeyCode)] = [
    ("a", 0), ("s", 1), ("d", 2), ("f", 3), ("h", 4), ("g", 5), ("z", 6), ("x", 7), ("c", 8), ("v", 9),
    ("b", 11), ("q", 12), ("w", 13), ("e", 14), ("r", 15), ("y", 16), ("t", 17),
    ("1", 18), ("2", 19), ("3", 20), ("4", 21), ("6", 22), ("5", 23), ("=", 24), ("9", 25), ("7", 26),
    ("-", 27), ("8", 28), ("0", 29), ("]", 30), ("o", 31), ("u", 32), ("[", 33), ("i", 34), ("p", 35),
    ("l", 37), ("j", 38), ("'", 39), ("k", 40), (";", 41), ("\\", 42),
    (",", 43), ("/", 44), ("n", 45), ("m", 46), (".", 47), (" ", 49), ("`", 50),
  ]
  for (ch, code) in unshifted { map[ch] = (code, false) }
  for ch in "abcdefghijklmnopqrstuvwxyz" {
    if let (code, _) = map[ch] { map[Character(ch.uppercased())] = (code, true) }
  }
  let shifted: [(Character, Character)] = [
    ("!", "1"), ("@", "2"), ("#", "3"), ("$", "4"), ("%", "5"), ("^", "6"), ("&", "7"), ("*", "8"),
    ("(", "9"), (")", "0"), ("_", "-"), ("+", "="), ("{", "["), ("}", "]"), ("|", "\\"),
    (":", ";"), ("\"", "'"), ("<", ","), (">", "."), ("?", "/"), ("~", "`"),
  ]
  for (ch, base) in shifted {
    if let (code, _) = map[base] { map[ch] = (code, true) }
  }
  return map
}()

func typeText(_ text: String) throws {
  try requireAccessibility()
  let src = CGEventSource(stateID: .hidSystemState)
  var pending = ""
  func flushPending() {
    guard !pending.isEmpty else { return }
    let units = Array(pending.utf16)
    var i = 0
    while i < units.count {
      let chunk = Array(units[i..<min(i + 20, units.count)])
      let down = CGEvent(keyboardEventSource: src, virtualKey: 0, keyDown: true)
      down?.keyboardSetUnicodeString(stringLength: chunk.count, unicodeString: chunk)
      down?.post(tap: .cghidEventTap)
      let up = CGEvent(keyboardEventSource: src, virtualKey: 0, keyDown: false)
      up?.keyboardSetUnicodeString(stringLength: chunk.count, unicodeString: chunk)
      up?.post(tap: .cghidEventTap)
      i += 20
    }
    pending = ""
  }
  for ch in text {
    let mapped: (CGKeyCode, Bool)?
    switch ch {
    case "\n", "\r": mapped = (36, false)
    case "\t": mapped = (48, false)
    default: mapped = textKeyMap[ch]
    }
    guard let (code, shift) = mapped else {
      pending.append(ch)
      continue
    }
    flushPending()
    var flags: CGEventFlags = []
    if shift {
      flags.insert(.maskShift)
      let shiftDown = CGEvent(keyboardEventSource: src, virtualKey: 56, keyDown: true)
      shiftDown?.type = .flagsChanged
      shiftDown?.flags = .maskShift
      shiftDown?.post(tap: .cghidEventTap)
      usleep(30_000)
    }
    let down = CGEvent(keyboardEventSource: src, virtualKey: code, keyDown: true)
    down?.flags = flags
    down?.post(tap: .cghidEventTap)
    usleep(80_000)
    let up = CGEvent(keyboardEventSource: src, virtualKey: code, keyDown: false)
    up?.flags = flags
    up?.post(tap: .cghidEventTap)
    if shift {
      usleep(30_000)
      let shiftUp = CGEvent(keyboardEventSource: src, virtualKey: 56, keyDown: false)
      shiftUp?.type = .flagsChanged
      shiftUp?.flags = []
      shiftUp?.post(tap: .cghidEventTap)
    }
  }
  flushPending()
}

/// A modifier spec (`control`, `cmd,shift`, `ctrl+alt`) → CGEventFlags.
func modifierFlags(_ spec: String) -> CGEventFlags {
  var flags: CGEventFlags = []
  for raw in spec.lowercased().split(whereSeparator: { $0 == "," || $0 == "+" }) {
    let t = String(raw).trimmingCharacters(in: .whitespaces)
    if ["cmd", "command", "⌘"].contains(t) { flags.insert(.maskCommand) }
    else if t == "shift" { flags.insert(.maskShift) }
    else if ["alt", "option", "opt"].contains(t) { flags.insert(.maskAlternate) }
    else if ["ctrl", "control"].contains(t) { flags.insert(.maskControl) }
  }
  return flags
}

func click(x: Double, y: Double, button: String, modifiers: CGEventFlags = []) throws {
  try requireAccessibility()
  let pt = CGPoint(x: x, y: y)
  let src = CGEventSource(stateID: .hidSystemState)
  let right = button == "right"
  let downType: CGEventType = right ? .rightMouseDown : .leftMouseDown
  let upType: CGEventType = right ? .rightMouseUp : .leftMouseUp
  let mb: CGMouseButton = right ? .right : .left
  // Hover → 50 ms → down → 70 ms → up. Posting move+down+up in the same instant is
  // dropped by a guest view (VirtualBuddy's VZVirtualMachineView) and by TCC toggle
  // controls — measured: the walk had to hand-send move, wait 0.5–0.8 s,
  // then click, and a click-only landed roughly half the time. 0.12 s per click, no
  // retry.
  CGEvent(mouseEventSource: src, mouseType: .mouseMoved, mouseCursorPosition: pt, mouseButton: .left)?
    .post(tap: .cghidEventTap)
  usleep(50_000)
  // `--modifiers control` etc. (avatar gestures): the flags ride
  // the down and up events so AppKit reads them in NSEvent.modifierFlags.
  let down = CGEvent(mouseEventSource: src, mouseType: downType, mouseCursorPosition: pt, mouseButton: mb)
  down?.flags = modifiers
  down?.post(tap: .cghidEventTap)
  usleep(70_000)
  let up = CGEvent(mouseEventSource: src, mouseType: upType, mouseCursorPosition: pt, mouseButton: mb)
  up?.flags = modifiers
  up?.post(tap: .cghidEventTap)
}

func movePointer(x: Double, y: Double) throws {
  try requireAccessibility()
  let pt = CGPoint(x: x, y: y)
  let src = CGEventSource(stateID: .hidSystemState)
  CGEvent(mouseEventSource: src, mouseType: .mouseMoved, mouseCursorPosition: pt, mouseButton: .left)?
    .post(tap: .cghidEventTap)
}

/// A scroll-wheel event at `x,y` (CG coordinates): `dy` lines down for a positive
/// value (the wheel notch direction), `dx` lines sideways. The pointer is moved
/// there first and the event carries the same location, so the window under the
/// pointer receives it.
func scrollAt(x: Double, y: Double, dy: Int32, dx: Int32) throws {
  try requireAccessibility()
  let pt = CGPoint(x: x, y: y)
  let src = CGEventSource(stateID: .hidSystemState)
  CGEvent(mouseEventSource: src, mouseType: .mouseMoved, mouseCursorPosition: pt, mouseButton: .left)?
    .post(tap: .cghidEventTap)
  usleep(50_000)
  if dy != 0 || dx != 0 {
    let e = CGEvent(
      scrollWheelEvent2Source: src, units: .line, wheelCount: 2, wheel1: dy, wheel2: dx, wheel3: 0)
    e?.location = pt
    e?.post(tap: .cghidEventTap)
    usleep(50_000)
  }
}

/// A press → interpolated drag → release. The helper's `click` posts down+up in
/// the same instant; a view that resizes/moves in `mouseDragged` (the agent
/// view's resize grip, a slider, a window edge) needs the dragged events in
/// between, spaced so AppKit delivers them.
func drag(
  x1: Double, y1: Double, x2: Double, y2: Double, steps: Int, durationMs: Int, button: String
) throws {
  try requireAccessibility()
  let src = CGEventSource(stateID: .hidSystemState)
  let right = button == "right"
  let downType: CGEventType = right ? .rightMouseDown : .leftMouseDown
  let dragType: CGEventType = right ? .rightMouseDragged : .leftMouseDragged
  let upType: CGEventType = right ? .rightMouseUp : .leftMouseUp
  let mb: CGMouseButton = right ? .right : .left
  let start = CGPoint(x: x1, y: y1)
  let end = CGPoint(x: x2, y: y2)
  let n = max(1, steps)
  let gapUs = UInt32(max(0, durationMs) * 1000 / n)
  CGEvent(mouseEventSource: src, mouseType: .mouseMoved, mouseCursorPosition: start, mouseButton: mb)?
    .post(tap: .cghidEventTap)
  usleep(60_000)
  CGEvent(mouseEventSource: src, mouseType: downType, mouseCursorPosition: start, mouseButton: mb)?
    .post(tap: .cghidEventTap)
  usleep(60_000)
  for i in 1...n {
    let t = Double(i) / Double(n)
    let p = CGPoint(x: x1 + (x2 - x1) * t, y: y1 + (y2 - y1) * t)
    CGEvent(mouseEventSource: src, mouseType: dragType, mouseCursorPosition: p, mouseButton: mb)?
      .post(tap: .cghidEventTap)
    if gapUs > 0 { usleep(gapUs) }
  }
  usleep(60_000)
  CGEvent(mouseEventSource: src, mouseType: upType, mouseCursorPosition: end, mouseButton: mb)?
    .post(tap: .cghidEventTap)
}

// MARK: - argv

func optionValue(_ args: [String], _ name: String) -> String? {
  guard let i = args.firstIndex(of: name), i + 1 < args.count else { return nil }
  return args[i + 1]
}

@main
struct ScreenCLI {
  static func main() async {
    let argv = Array(CommandLine.arguments.dropFirst())
    guard let cmd = argv.first else {
      fail(ScreenError(code: "usage", message: "usage: skysuit-screen displays|permissions|request|screenshot|ax-tree|windows|place|click|move|scroll|drag|key|type", remedy: nil))
    }
    let rest = Array(argv.dropFirst())
    do {
      switch cmd {
      case "displays":
        emit(displays())
      case "permissions":
        emit([
          "screenRecording": CGPreflightScreenCaptureAccess(),
          "accessibility": AXIsProcessTrusted(),
          "platform": "darwin",
        ])
      case "request":
        // Ask macOS for the two grants computer use needs. Screen Recording:
        // CGRequestScreenCaptureAccess() shows the system prompt and adds this
        // app to System Settings (no-op when already decided). Accessibility:
        // AXIsProcessTrustedWithOptions(prompt: true) shows the AX prompt.
        let screenRequested = CGRequestScreenCaptureAccess()
        let axOptions = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        let axRequested = AXIsProcessTrustedWithOptions(axOptions)
        emit([
          "screenRecording": CGPreflightScreenCaptureAccess(),
          "accessibility": AXIsProcessTrusted(),
          "requested": ["screenRecording": screenRequested, "accessibility": axRequested],
          "platform": "darwin",
        ])
      case "screenshot":
        let out = optionValue(rest, "--out") ?? NSTemporaryDirectory() + "skysuit-screen.png"
        let displayId = rest.first.flatMap { $0.hasPrefix("--") ? nil : $0 }
        let result = try await screenshot(displayId: displayId, out: out)
        emit(result)
      case "ax-tree":
        let limit = Int(optionValue(rest, "--limit") ?? "") ?? 400
        let depth = Int(optionValue(rest, "--depth") ?? "") ?? 10
        let result = try axTree(limit: max(1, limit), depth: max(0, depth))
        emit(result)
      case "windows":
        emit(windowsCommand())
      case "place":
        guard let id = optionValue(rest, "--id"),
          let x = Double(optionValue(rest, "--x") ?? ""), let y = Double(optionValue(rest, "--y") ?? ""),
          let w = Double(optionValue(rest, "--w") ?? ""), let h = Double(optionValue(rest, "--h") ?? "")
        else {
          fail(ScreenError(code: "usage", message: "place needs --id <window id> --x <n> --y <n> --w <n> --h <n>", remedy: nil))
        }
        let result = try placeWindow(id: id, rect: ["x": x, "y": y, "width": w, "height": h])
        emit(result)
      case "click":
        guard let x = Double(optionValue(rest, "--x") ?? ""), let y = Double(optionValue(rest, "--y") ?? "") else {
          fail(ScreenError(code: "usage", message: "click needs --x <n> --y <n>", remedy: nil))
        }
        let button = optionValue(rest, "--button") ?? "left"
        let modifiers = modifierFlags(optionValue(rest, "--modifiers") ?? "")
        try click(x: x, y: y, button: button, modifiers: modifiers)
        emit(["clicked": ["x": x, "y": y], "button": button])
      case "move":
        guard let x = Double(optionValue(rest, "--x") ?? ""), let y = Double(optionValue(rest, "--y") ?? "") else {
          fail(ScreenError(code: "usage", message: "move needs --x <n> --y <n>", remedy: nil))
        }
        try movePointer(x: x, y: y)
        emit(["moved": ["x": x, "y": y]])
      case "scroll":
        guard let x = Double(optionValue(rest, "--x") ?? ""), let y = Double(optionValue(rest, "--y") ?? "") else {
          fail(ScreenError(code: "usage", message: "scroll needs --x <n> --y <n> --dy <lines> [--dx <lines>]", remedy: nil))
        }
        let dy = Int32(optionValue(rest, "--dy") ?? "") ?? 0
        let dx = Int32(optionValue(rest, "--dx") ?? "") ?? 0
        try scrollAt(x: x, y: y, dy: dy, dx: dx)
        emit(["scrolled": ["x": x, "y": y, "dy": dy, "dx": dx]])
      case "drag":
        guard
          let x1 = Double(optionValue(rest, "--x1") ?? ""), let y1 = Double(optionValue(rest, "--y1") ?? ""),
          let x2 = Double(optionValue(rest, "--x2") ?? ""), let y2 = Double(optionValue(rest, "--y2") ?? "")
        else {
          fail(ScreenError(code: "usage", message: "drag needs --x1 <n> --y1 <n> --x2 <n> --y2 <n>", remedy: nil))
        }
        let steps = Int(optionValue(rest, "--steps") ?? "") ?? 12
        let durationMs = Int(optionValue(rest, "--duration") ?? "") ?? 300
        let button = optionValue(rest, "--button") ?? "left"
        try drag(x1: x1, y1: y1, x2: x2, y2: y2, steps: steps, durationMs: durationMs, button: button)
        emit(["dragged": ["from": ["x": x1, "y": y1], "to": ["x": x2, "y": y2], "steps": steps, "durationMs": durationMs], "button": button])
      case "key":
        guard let combo = rest.first else {
          fail(ScreenError(code: "usage", message: "key needs a combo like cmd+shift+4", remedy: nil))
        }
        try key(combo)
        emit(["pressed": combo])
      case "type":
        let text = rest.joined(separator: " ")
        try typeText(text)
        emit(["typed": true])
      default:
        fail(ScreenError(code: "usage", message: "unknown subcommand '\(cmd)'", remedy: nil))
      }
    } catch let e as ScreenError {
      fail(e)
    } catch {
      fail(ScreenError(code: "failed", message: "\(error)", remedy: nil))
    }
  }
}
