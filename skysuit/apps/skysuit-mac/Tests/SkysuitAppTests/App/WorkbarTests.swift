import AppKit
import XCTest
@testable import SkysuitApp

/// the workbar: the app's own menubar-style strip under the macOS
/// menubar. Spec-driven (workbar.json), left/right aligned like the mac menubar, the
/// four starting toggles (computer use with its Mouse/Keyboard dropdown · computer
/// vision · mic · webcam), optional, and the computer-use gate behind it.
final class WorkbarTests: XCTestCase {
  private func tempDir() -> URL {
    let dir = URL(fileURLWithPath: "/tmp/sw-workbar-\(UUID().uuidString.prefix(8))", isDirectory: true)
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
  }

  // MARK: the default spec

  func testDefaultSpecIsTheTogglesOnTheRight() {
    let items = WorkbarSpec.default.items
    XCTAssertEqual(items.map(\.id), ["computer-use", "vision", "mic", "webcam", "speaking"])
    XCTAssertEqual(items.map(\.kind), ["toggle", "toggle", "toggle", "toggle", "toggle"])
    XCTAssertEqual(items.map(\.action), ["computer-use", "vision", "mic", "webcam", "speaking"])
    XCTAssertTrue(items.allSatisfy { $0.side == "right" }, "the starting toggles sit on the right side")

    let computerUse = items[0]
    XCTAssertEqual(computerUse.options.map(\.id), ["mouse", "keyboard"])
    XCTAssertEqual(computerUse.options.map { WorkbarSpec.optionAction(computerUse, $0) }, [
      "computer-use-mouse", "computer-use-keyboard",
    ])
    // icon-only by default 
    XCTAssertTrue(items.allSatisfy { $0.label == nil }, "the default toggles carry no text label")
  }

  func testSpecReadFallsBackToTheDefaultAndSkipsBadRows() throws {
    let dir = tempDir()
    XCTAssertEqual(WorkbarSpec.read(in: dir), .default, "no file ⇒ the default four toggles")

    let json = """
      {"id":"mine","items":[
        {"id":"note","kind":"text","side":"left","text":"WORKBAR"},
        {"id":"gear","kind":"button","action":"settings","label":"Settings","icon":"gearshape"},
        {"id":"cu","kind":"toggle","action":"computer-use","options":[
          {"id":"mouse","label":"Mouse","action":"computer-use-mouse"}
        ]},
        {"id":"broken","kind":"nonsense"}
      ]}
      """
    try json.write(to: WorkbarSpec.path(in: dir), atomically: true, encoding: .utf8)
    let spec = WorkbarSpec.read(in: dir)
    XCTAssertEqual(spec.id, "mine")
    XCTAssertEqual(spec.items.map(\.id), ["note", "gear", "cu"], "the bad row is dropped")
    XCTAssertEqual(spec.items[0].side, "left")
    XCTAssertEqual(spec.items[0].text, "WORKBAR")
    XCTAssertEqual(spec.items[1].kind, "button")
    XCTAssertEqual(spec.items[1].action, "settings")
    XCTAssertEqual(spec.items[2].options.count, 1)

    // an empty items list falls back to the default rather than an empty bar
    try "{\"items\":[]}".write(to: WorkbarSpec.path(in: dir), atomically: true, encoding: .utf8)
    XCTAssertEqual(WorkbarSpec.read(in: dir), .default)
  }

  func testSpecWriteRoundTrips() {
    let dir = tempDir()
    WorkbarSpec.write(.default, in: dir)
    let back = WorkbarSpec.read(in: dir)
    XCTAssertEqual(back.items.map(\.id), WorkbarSpec.defaultItems.map(\.id))
    XCTAssertEqual(back.items.map(\.action), WorkbarSpec.defaultItems.map(\.action))
    XCTAssertEqual(back.items[0].options.map(\.id), ["mouse", "keyboard"])
  }

  // MARK: the geometry

  func testBarFrameIsOneMenubarHeightRightUnderTheMenuBar() {
    // the my-mac built-in display: 1800×1169, visible 45→1130, menu bar 39 pt
    let frame = NSRect(x: 0, y: 0, width: 1800, height: 1169)
    let visible = NSRect(x: 0, y: 45, width: 1800, height: 1085)
    let height = WorkbarLayout.menuBarHeight(frame: frame, visibleFrame: visible, safeTop: 38)
    XCTAssertEqual(height, 39)
    let bar = WorkbarLayout.barFrame(frame: frame, menuBarHeight: height, height: height)
    XCTAssertEqual(bar.width, 1800, "full screen width")
    XCTAssertEqual(bar.height, 39, "the same height as the mac menubar")
    XCTAssertEqual(bar.maxY, frame.maxY - height, "its top edge is the menu bar's bottom edge")
    XCTAssertEqual(bar.minY, frame.maxY - 2 * height)
    // a themed height keeps the bar under the menu bar, not at its own doubled height
    let short = WorkbarLayout.barFrame(frame: frame, menuBarHeight: height, height: 28)
    XCTAssertEqual(short.maxY, frame.maxY - height)
    XCTAssertEqual(short.height, 28)
  }

  func testTheDefaultBarIsSlightlyShorterThanTheMenuBar() {
    // the suit, 2026-12-25T11:16Z: "slightly shorter, not as tall as it is now" — a
    // 39 pt menu bar gets a 32 pt bar (7 pt shorter), room for the 27 pt item pill.
    let height = WorkbarLayout.defaultHeight(menuBarHeight: 39)
    XCTAssertEqual(height, 32)
    XCTAssertGreaterThanOrEqual(height, WorkbarLayout.itemHeight + 5)
    XCTAssertEqual(
      WorkbarLayout.defaultHeight(menuBarHeight: 24), 24,
      "a short menu bar is never undercut and the bar is never taller than it")
    // a themed height still wins over the default
    let fixed = WorkbarLayout.barFrame(frame: NSRect(x: 0, y: 0, width: 1800, height: 1169), menuBarHeight: 39, height: 30)
    XCTAssertEqual(fixed.height, 30)
    XCTAssertEqual(fixed.maxY, 1169 - 39)
  }

  func testMenuBarHeightFallsBackWhenTheMenuBarIsHidden() {
    let frame = NSRect(x: 0, y: 0, width: 1440, height: 900)
    XCTAssertEqual(
      WorkbarLayout.menuBarHeight(frame: frame, visibleFrame: frame, safeTop: 38), 38,
      "no menu bar in the frame diff ⇒ the safe-area top")
    XCTAssertEqual(
      WorkbarLayout.menuBarHeight(frame: frame, visibleFrame: frame, safeTop: 0), 24,
      "no notch either ⇒ the classic 24 pt")
  }

  func testLayoutAlignsTheLeftGroupLeftAndTheRightGroupRight() {
    let spec = WorkbarSpec(id: "t", items: [
      WorkbarItem(id: "left-text", kind: "text", side: "left", text: "SKYSUIT"),
      WorkbarItem(id: "mic", kind: "toggle", side: "right", action: "mic"),
      WorkbarItem(id: "webcam", kind: "toggle", side: "right", action: "webcam"),
    ])
    let placed = WorkbarLayout.place(spec: spec, width: 1800, height: 39)
    XCTAssertEqual(placed.map(\.item.id), ["left-text", "mic", "webcam"])

    XCTAssertEqual(placed[0].rect.minX, WorkbarLayout.edgeInset, "a left-side element hugs the left edge")
    let right = placed.filter { !$0.item.onLeft }
    XCTAssertEqual(right.last?.rect.maxX, 1800 - WorkbarLayout.edgeInset, "the right group ends at the right edge")
    XCTAssertEqual(
      right[0].rect.maxX + WorkbarLayout.itemGap, right[1].rect.minX,
      "the right group keeps the spec's order left to right, one gap apart")
    for p in placed { XCTAssertEqual(p.rect.height, 39, "every hit target is the bar's full height") }
  }

  func testDefaultTogglesSitAtTheRightEdgeInOrderWithADropdownOnComputerUse() {
    let placed = WorkbarLayout.place(spec: .default, width: 1800, height: 39)
    XCTAssertEqual(placed.map(\.item.id), ["computer-use", "vision", "mic", "webcam", "speaking"])
    XCTAssertEqual(placed.last?.rect.maxX, 1800 - WorkbarLayout.edgeInset)
    XCTAssertNotNil(placed[0].chevronRect, "computer use carries the dropdown chevron")
    XCTAssertNil(placed[1].chevronRect, "a plain toggle has no chevron")
    for p in placed {
      XCTAssertNotNil(p.iconRect, "\(p.item.id) draws an icon")
      XCTAssertNil(p.textRect, "\(p.item.id) is icon-only by default")
      XCTAssertNotNil(p.dotRect, "\(p.item.id) reserves the ON dot beside its glyph")
    }
    // non-overlapping in spec order
    for (a, b) in zip(placed, placed.dropFirst()) {
      XCTAssertLessThan(a.rect.maxX, b.rect.minX + 0.001)
    }
  }

  // MARK: the state symbols

  func testTheToggleGlyphFollowsItsState() {
    let mic = WorkbarSpec.defaultItems[2]
    XCTAssertEqual(WorkbarGlyph.of(mic, state: WorkbarItemState(on: true)), .mic(off: false))
    XCTAssertEqual(WorkbarGlyph.of(mic, state: WorkbarItemState(on: false)), .mic(off: true))
    let webcam = WorkbarSpec.defaultItems[3]
    XCTAssertEqual(WorkbarGlyph.of(webcam, state: WorkbarItemState(on: true)), .webcam(off: false))
    XCTAssertEqual(WorkbarGlyph.of(webcam, state: WorkbarItemState(on: false)), .webcam(off: true))
    let speaking = WorkbarSpec.defaultItems[4]
    XCTAssertEqual(WorkbarGlyph.of(speaking, state: WorkbarItemState(on: true)), .speaking(off: false))
    XCTAssertEqual(WorkbarGlyph.of(speaking, state: WorkbarItemState(on: false)), .speaking(off: true))
    let vision = WorkbarSpec.defaultItems[1]
    XCTAssertEqual(WorkbarGlyph.of(vision, state: WorkbarItemState(on: true)), .vision(off: false))
    // computer use is off only when neither half is on (mixed keeps the plain glyph)
    let computerUse = WorkbarSpec.defaultItems[0]
    XCTAssertEqual(WorkbarGlyph.of(computerUse, state: WorkbarItemState(on: true)), .computerUse(off: false))
    XCTAssertEqual(
      WorkbarGlyph.of(computerUse, state: WorkbarItemState(on: false, mixed: true)),
      .computerUse(off: false))
    XCTAssertEqual(WorkbarGlyph.of(computerUse, state: WorkbarItemState(on: false)), .computerUse(off: true))

    // an explicit icon in the spec wins (an SF Symbol name)
    let custom = WorkbarItem(id: "x", kind: "toggle", action: "mic", icon: "bell")
    XCTAssertEqual(WorkbarGlyph.of(custom, state: WorkbarItemState(on: true)), .symbol("bell"))
  }

  // MARK: the computer-use gate

  func testComputerUseRefusalNamesTheHalfThatIsOff() {
    XCTAssertNotNil(ComputerUseRefusal.refusal(kind: "click", mouse: false, keyboard: true))
    XCTAssertTrue(
      ComputerUseRefusal.refusal(kind: "drag", mouse: false, keyboard: true)!.contains("mouse"))
    XCTAssertNil(ComputerUseRefusal.refusal(kind: "move", mouse: true, keyboard: false))
    XCTAssertTrue(
      ComputerUseRefusal.refusal(kind: "type", mouse: true, keyboard: false)!.contains("keyboard"))
    XCTAssertNil(ComputerUseRefusal.refusal(kind: "key", mouse: false, keyboard: true))
    XCTAssertNil(
      ComputerUseRefusal.refusal(kind: "place", mouse: false, keyboard: false),
      "window placement is accessibility, not pointer or keyboard input")
    XCTAssertNil(ComputerUseRefusal.refusal(kind: "click", mouse: true, keyboard: true))
  }

  func testComputerUseStateRoundTripsOnDisk() {
    let dir = tempDir()
    XCTAssertNil(ComputerUseState.read(in: dir))
    ComputerUseState.write(in: dir, mouse: true, keyboard: false)
    let back = ComputerUseState.read(in: dir)
    XCTAssertEqual(back?.mouse, true)
    XCTAssertEqual(back?.keyboard, false)
    XCTAssertNotNil(back?.at)
    XCTAssertEqual(ComputerUseState.path(in: dir).lastPathComponent, "computer-use.json")
  }

  // MARK: the menubar row

  func testTheMenuBarHasTheWorkbarRow() {
    XCTAssertTrue(MenuBarLayout.topLevel.contains(.workbar))
    let menu = AppController().buildStatusMenu()
    XCTAssertTrue(
      menu.items.contains { $0.title == "Workbar" && $0.action != nil },
      "the menubar icon menu carries the Workbar show/hide toggle")
  }

  // MARK: the look 

  func testThemeResolvesOverrideOverSkinOverDefault() {
    let skin = ["surface": "#0d0b1ae6", "ink": "#efeaff", "ink-dim": "#9b93bf", "accent": "#9d7bff"]
    // no override, a skin: the bar follows the macOS menu bar, NOT the skin palette
    let fromSkin = WorkbarTheme.resolve(override: nil, skinPalette: skin)
    XCTAssertNil(
      fromSkin.backgroundHex,
      "the skin palette's surface is NOT the strip's fill — the bar stays transparent like the mac menu bar")
    XCTAssertNil(fromSkin.inkHex, "the skin palette's ink does not paint the strip — white template ink")
    XCTAssertNil(fromSkin.inkDimHex, "the skin palette's dim ink does not paint the strip either")
    XCTAssertNil(fromSkin.accentHex, "no accent on ON — macOS menu bar glyphs are white, not blue")
    XCTAssertNil(fromSkin.height, "no height override ⇒ the default bar height (shorter than the menu bar)")
    XCTAssertEqual(fromSkin.fontSize, 13)
    XCTAssertFalse(fromSkin.separator, "no hairline by default — the mac menu bar has none")

    // no skin, no override: the app default — no fill (transparent), white template ink
    let plain = WorkbarTheme.resolve(override: nil, skinPalette: nil)
    XCTAssertNil(plain.backgroundHex, "no hex ⇒ no fill — transparent like the mac menu bar")
    XCTAssertNil(plain.inkHex)
    XCTAssertNil(plain.accentHex)
    XCTAssertEqual(plain.ink, .white, "the macOS menu bar's template ink is white")
    XCTAssertEqual(
      plain.stateInk(WorkbarItemState(on: true)), .white,
      "ON paints in white, not the skin accent")
    XCTAssertEqual(plain.dotColor(WorkbarItemState(on: true)), .white, "the lit dot is white too")

    // the user override beats the skin, field by field
    var override = WorkbarStyle()
    override.ink = "#ffffff"
    override.accent = "#4da3ff"
    override.height = 30
    override.fontSize = 12
    override.separator = false
    let mixed = WorkbarTheme.resolve(override: override, skinPalette: skin)
    XCTAssertEqual(mixed.inkHex, "#ffffff", "the override's ink wins")
    XCTAssertNil(mixed.backgroundHex, "an unset fill still leaves the strip transparent")
    XCTAssertEqual(mixed.accentHex, "#4da3ff", "an explicit style accent still works")
    XCTAssertEqual(mixed.height, 30)
    XCTAssertEqual(mixed.fontSize, 12)
    XCTAssertFalse(mixed.separator)
  }

  func testStyleBlockRoundTripsThroughTheSpecFile() throws {
    let dir = tempDir()
    let json = """
      {"id":"styled","items":[{"id":"mic","kind":"toggle","action":"mic"}],
       "style":{"background":"#101010","opacity":0.8,"ink":"#ffffff","accent":"#4da3ff","height":32,"fontSize":12,"separator":false}}
      """
    try json.write(to: WorkbarSpec.path(in: dir), atomically: true, encoding: .utf8)
    let spec = WorkbarSpec.read(in: dir)
    XCTAssertEqual(spec.style?.background, "#101010")
    XCTAssertEqual(spec.style?.opacity, 0.8)
    XCTAssertEqual(spec.style?.ink, "#ffffff")
    XCTAssertEqual(spec.style?.accent, "#4da3ff")
    XCTAssertEqual(spec.style?.height, 32)
    XCTAssertEqual(spec.style?.fontSize, 12)
    XCTAssertEqual(spec.style?.separator, false)

    WorkbarSpec.write(spec, in: dir)
    let back = WorkbarSpec.read(in: dir)
    XCTAssertEqual(back.style, spec.style)
    XCTAssertEqual(back.items.map(\.id), ["mic"])
  }

  func testTheSpeakingGateStateRoundTripsOnDisk() {
    let dir = tempDir()
    XCTAssertNil(SpeakingState.read(in: dir))
    SpeakingState.write(in: dir, enabled: false)
    XCTAssertEqual(SpeakingState.read(in: dir)?.enabled, false)
    XCTAssertEqual(SpeakingState.path(in: dir).lastPathComponent, "speaking.json")
  }

  func testSkinWorkbarBlockMergesUnderTheUserOverride() {
    var skin = WorkbarStyle()
    skin.background = "#000000"
    skin.accent = "#ff0000"
    var user = WorkbarStyle()
    user.accent = "#00ff00"
    let theme = WorkbarTheme.resolve(override: user, skin: skin, skinPalette: nil)
    XCTAssertEqual(theme.backgroundHex, "#000000", "the skin's own workbar block")
    XCTAssertEqual(theme.accentHex, "#00ff00", "the user override beats the skin")
  }

  // MARK: clicks

  func testClickingAToggleFiresItsAction() {
    let view = WorkbarView(frame: NSRect(x: 0, y: 0, width: 1800, height: 39))
    view.spec = .default
    view.theme = .default
    var fired: [String] = []
    view.onActivate = { fired.append($0.id) }

    let placed = WorkbarLayout.place(spec: .default, width: 1800, height: 39)
    let mic = placed.first { $0.item.id == "mic" }!
    let point = NSPoint(x: mic.rect.midX, y: mic.rect.midY)
    let event = NSEvent.mouseEvent(
      with: .leftMouseDown, location: point, modifierFlags: [], timestamp: 0, windowNumber: 0,
      context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
    view.mouseDown(with: event)
    XCTAssertEqual(fired, ["mic"], "a click on the mic toggle runs its action")
  }

  // MARK: two-finger tap → the HUD element 

  func testATwoFingerTapShowsHidesTheHudElementOfTheToggle() {
    XCTAssertEqual(WorkbarHud.target(for: "vision"), .agentView)
    XCTAssertEqual(WorkbarHud.target(for: "webcam"), .webcam)
    XCTAssertNil(WorkbarHud.target(for: "mic"), "the mic toggle has no HUD element")
    XCTAssertNil(WorkbarHud.target(for: "speaking"))
    XCTAssertNil(WorkbarHud.target(for: "computer-use"))
    XCTAssertNil(WorkbarHud.target(for: "workboard"))

    let view = WorkbarView(frame: NSRect(x: 0, y: 0, width: 1800, height: 39))
    view.spec = .default
    view.theme = .default
    var hud: [String] = []
    var activated: [String] = []
    view.onHud = { item, target in hud.append("\(item.id)>\(target.rawValue)") }
    view.onActivate = { activated.append($0.id) }

    let placed = WorkbarLayout.place(spec: .default, width: 1800, height: 39)
    func tap(_ id: String) {
      let hit = placed.first { $0.item.id == id }!
      let event = NSEvent.mouseEvent(
        with: .rightMouseDown, location: NSPoint(x: hit.rect.midX, y: hit.rect.midY),
        modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, eventNumber: 1,
        clickCount: 1, pressure: 1)!
      view.rightMouseDown(with: event)
    }

    tap("vision")
    tap("webcam")
    tap("mic")
    XCTAssertEqual(
      hud, ["vision>agentView", "webcam>webcam"],
      "a two-finger tap toggles the HUD of vision and webcam; mic has none")
    XCTAssertTrue(activated.isEmpty, "the two-finger tap never flips the switch")
  }
}
