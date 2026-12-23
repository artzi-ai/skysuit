import AppKit
import XCTest
@testable import SkysuitApp

/// The menubar icon popup as re-organised on the skysuit-menubar: seven hairline-separated sections — AGENT · CONTROL · SKIN · VIEW · DEBUG ·
/// WINDOWS/SETTINGS · ABOUT & FEEDBACK — every toggle ONE checked row, and the submenus
/// (Webcam · Layers · Settings · Audio · Feedback · Menu bar icon).
final class MenuBarLayoutTests: XCTestCase {
  private func builtMenu() -> NSMenu { AppController().buildStatusMenu() }

  /// A controller with its SkinController loaded from the repo's own skins.
  private func loaded() -> (AppController, NSMenu) {
    let controller = AppController()
    let menu = controller.buildStatusMenu()
    let skins = SkinController(root: repoRootForMenuBarLayout)
    controller.skins = skins
    skins.reload(initial: true)
    controller.rebuildSkinMenu()
    return (controller, menu)
  }

  /// Depth-first walk of a menu's items: the item itself + every submenu's items.
  private func allItems(_ menu: NSMenu) -> [NSMenuItem] {
    var out: [NSMenuItem] = []
    for item in menu.items {
      out.append(item)
      if let sub = item.submenu { out.append(contentsOf: allItems(sub)) }
    }
    return out
  }

  private func item(_ menu: NSMenu, _ title: String) -> NSMenuItem? {
    allItems(menu).first { $0.title == title }
  }

  // MARK: the top-level order

  func testTheTopLevelOrderIsTheSevenJamSections() {
    let top = MenuBarLayout.topLevel
    XCTAssertEqual(Array(top.prefix(4)), [.version, .separator, .agent, .switchAgent])

    let sections: [MenuBarLayout.TopLevel] = [.agent, .mute, .skin, .avatar, .debugView, .chat, .feedback, .quit]
    let indexes = sections.map { top.firstIndex(of: $0)! }
    XCTAssertEqual(
      indexes, indexes.sorted(),
      "AGENT → CONTROL → SKIN → VIEW → DEBUG → WINDOWS/SETTINGS → ABOUT & FEEDBACK")

    // Skin options sits directly below the Skin submenu at top level.
    let skin = top.firstIndex(of: .skin)!
    XCTAssertEqual(top.firstIndex(of: .skinOptions), skin + 1)

    // CONTROL = the three hot rows, in order.
    let mute = top.firstIndex(of: .mute)!
    XCTAssertEqual(Array(top[mute..<(mute + 3)]), [.mute, .stop, .disable])

    // VIEW = avatar · clean view · what the agent sees · Webcam ▸ · Layers ▸ · Workbar.
    let avatar = top.firstIndex(of: .avatar)!
    XCTAssertEqual(
      Array(top[avatar..<(avatar + 6)]),
      [.avatar, .cleanMode, .agentView, .webcam, .layers, .workbar])

    // DEBUG = Debug view · Timings.
    let debug = top.firstIndex(of: .debugView)!
    XCTAssertEqual(Array(top[debug..<(debug + 2)]), [.debugView, .timings])

    // WINDOWS / SETTINGS = Chat… · Settings ▸.
    let chat = top.firstIndex(of: .chat)!
    XCTAssertEqual(Array(top[chat..<(chat + 2)]), [.chat, .settings])
  }

  func testTheBuiltMenuReadsTopDownAsTheJamLayout() throws {
    let menu = builtMenu()
    let titles = menu.items.map(\.title)
    XCTAssertEqual(titles.first, "Skysuit \(BuildInfo.display())")
    XCTAssertFalse(menu.items[0].isEnabled, "the version header is a disabled label")

    // AGENT: the agent toggle + Switch to.
    XCTAssertTrue(titles[2].hasSuffix(" agent"), "the agent toggle is the first actionable row, got \(titles[2])")
    XCTAssertEqual(titles[3], "Switch to")
    XCTAssertEqual(try XCTUnwrap(menu.items[3].submenu).title, "Switch to")

    // CONTROL: Active listening · STOP · Disable skysuit.
    let mute = try XCTUnwrap(titles.firstIndex(of: "Active listening"))
    XCTAssertEqual(titles[mute + 1], "STOP")
    XCTAssertTrue(titles[mute + 2].hasPrefix("Disable skysuit ("), "got \(titles[mute + 2])")

    // SKIN: Skin ▸ then Skin options ▸ directly below it.
    let skin = try XCTUnwrap(titles.firstIndex(of: "Skin"))
    XCTAssertEqual(titles[skin + 1], "Skin options")
    XCTAssertGreaterThan(skin, mute)

    // VIEW: avatar · clean view · what the agent sees · Webcam ▸ · Layers ▸ · Workbar.
    let avatar = try XCTUnwrap(titles.firstIndex { $0.hasPrefix("Avatar (") })
    XCTAssertTrue(titles[avatar + 1].hasPrefix("Hide all but the avatar ("))
    XCTAssertEqual(titles[avatar + 2], "What the agent sees")
    XCTAssertEqual(titles[avatar + 3], "Webcam")
    XCTAssertEqual(titles[avatar + 4], "Layers")
    XCTAssertEqual(titles[avatar + 5], "Workbar")
    XCTAssertNotNil(menu.items[avatar + 3].submenu, "Webcam is a submenu")
    XCTAssertNotNil(menu.items[avatar + 4].submenu, "Layers is a submenu")

    // DEBUG: Debug view · Timings.
    let debug = try XCTUnwrap(titles.firstIndex(of: "Debug view"))
    XCTAssertEqual(titles[debug + 1], "Timings (debug)")
    XCTAssertLessThan(avatar, debug)

    // WINDOWS / SETTINGS: Chat… · Settings ▸.
    let chat = try XCTUnwrap(titles.firstIndex(of: "Chat…"))
    XCTAssertEqual(titles[chat + 1], "Settings")
    XCTAssertNotNil(menu.items[chat + 1].submenu, "Settings is a submenu")
    XCTAssertLessThan(debug, chat)

    // ABOUT & FEEDBACK: Feedback ▸ · Request assistance… · Assist another Mac… · About · Quit.
    let feedback = try XCTUnwrap(titles.firstIndex(of: "Feedback"))
    XCTAssertNotNil(menu.items[feedback].submenu, "Feedback is a submenu")
    XCTAssertEqual(
      Array(titles[(feedback + 1)...]),
      ["Request assistance…", "Assist another Mac…", "About Skysuit", "Quit"])
    XCTAssertLessThan(chat, feedback)
  }

  func testTheShowHidePairsAreFoldedIntoOneCheckedToggle() throws {
    let menu = builtMenu()
    let all = allItems(menu).map(\.title)
    for gone in ["Show overlay demo", "Hide overlay demo", "Show drawing layer", "Hide drawing layer",
                 "Show debug view", "Hide debug view", "Show / hide avatar (⌥⌘A)"] {
      XCTAssertFalse(all.contains(gone), "\(gone) is folded into a single checked toggle")
    }
    for kept in ["Overlay demo", "Drawing layer", "Debug view"] {
      let row = try XCTUnwrap(item(menu, kept), "\(kept) toggle exists")
      XCTAssertNotNil(row.action, "\(kept) is clickable")
    }
  }

  func testTheViewSubmenusHoldTheWebcamAndTheLayers() throws {
    let menu = builtMenu()

    let webcam = try XCTUnwrap(menu.items.first { $0.title == "Webcam" }?.submenu)
    XCTAssertEqual(webcam.items.map(\.title), ["Webcam", "Webcam depth map", "Camera"])
    XCTAssertTrue(webcam.items.prefix(2).allSatisfy { $0.action != nil })
    // the Camera picker is a submenu of its own, holding at least the Auto row
    let camera = try XCTUnwrap(webcam.items.last?.submenu)
    XCTAssertEqual(camera.title, "Camera")
    XCTAssertEqual(camera.items.first?.title, CameraPicker.autoTitle)
    XCTAssertEqual(camera.items.first?.action, #selector(AppController.selectCameraDevice(_:)))

    let layers = try XCTUnwrap(menu.items.first { $0.title == "Layers" }?.submenu)
    XCTAssertEqual(
      layers.items.map(\.title),
      ["Overlay demo", "Drawing layer", "Draw freehand (interactive)", "Audio layer",
       "Live caption layer"])
    XCTAssertTrue(layers.items.allSatisfy { $0.action != nil })
  }

  func testTheSettingsSubmenuHoldsEverySettingsDoor() throws {
    let menu = builtMenu()
    let settings = try XCTUnwrap(menu.items.first { $0.title == "Settings" }?.submenu)
    XCTAssertEqual(settings.items.map(\.title), ["Settings…", "Permissions…", "Agents…", "Check for Updates…", "Audio"])
    let audio = try XCTUnwrap(settings.items.last?.submenu)
    XCTAssertEqual(audio.title, "Audio")
    XCTAssertEqual(audio.items.map(\.title), ["Audio models…", "Audio stack…"])

    let feedback = try XCTUnwrap(menu.items.first { $0.title == "Feedback" }?.submenu)
    XCTAssertEqual(feedback.items.map(\.title), ["Send feedback…", "Report a bug…"])
  }

  // MARK: the Skin submenu

  func testTheMixesLiveUnderTheirOwnSubmenuInsideSkin() {
    XCTAssertEqual(MenuBarLayout.skinSubmenu, [.skins, .mixes, .reload])
    XCTAssertEqual(MenuBarLayout.mixesTitle, "Mixes")
    XCTAssertEqual(MenuBarLayout.skinOptionsTitle, "Skin options")
  }

  func testTheSkinSubmenuCarriesMixesAsASubmenuAndTheOptionsArePopulated() throws {
    let (controller, menu) = loaded()
    let titles = menu.items.map(\.title)
    let skinIndex = try XCTUnwrap(titles.firstIndex(of: "Skin"))
    let skinMenu = try XCTUnwrap(menu.items[skinIndex].submenu)

    // Every skin in the pool is listed at the Skin submenu's top level, checked when active.
    let active = controller.skins?.activeIds ?? []
    XCTAssertFalse(active.isEmpty)
    for id in controller.skins?.pool.keys.sorted() ?? [] {
      XCTAssertTrue(skinMenu.items.contains { $0.title == id }, "skin \(id) is listed in Skin")
    }
    XCTAssertEqual(
      skinMenu.items.first { $0.title == active[0] }?.state, .on,
      "the active skin is checked")

    // The mixes are under their own submenu (not inline in the Skin list).
    let mixesItem = try XCTUnwrap(
      skinMenu.items.first { $0.title == MenuBarLayout.mixesTitle },
      "Mixes submenu in the Skin submenu")
    let mixesMenu = try XCTUnwrap(mixesItem.submenu)
    XCTAssertEqual(mixesMenu.title, "Mixes")
    let mixTitles = mixesMenu.items.map(\.title)
    XCTAssertTrue(
      mixTitles.contains { $0.hasPrefix("Mix: \(active.joined(separator: "+")) + ") },
      "mix rows read Mix: <active> + <id>, got \(mixTitles)")
    XCTAssertFalse(
      skinMenu.items.contains { $0.title.hasPrefix("Mix: ") },
      "no mix row at the Skin submenu's top level")

    // Skin options is a top-level submenu directly below Skin: the Menu bar icon radio
    // submenu (Skin icon / App wings icon) and the active skin's own action.
    let optionsIndex = try XCTUnwrap(titles.firstIndex(of: "Skin options"))
    XCTAssertEqual(optionsIndex, skinIndex + 1)
    let optionsMenu = try XCTUnwrap(menu.items[optionsIndex].submenu)
    let iconItem = try XCTUnwrap(
      optionsMenu.items.first { $0.title == MenuBarLayout.menuBarIconTitle },
      "the Menu bar icon submenu is in Skin options")
    let iconMenu = try XCTUnwrap(iconItem.submenu)
    XCTAssertEqual(iconMenu.title, "Menu bar icon")
    for choice in SkinMenuBarIcon.allCases {
      let row = try XCTUnwrap(
        iconMenu.items.first { $0.title == choice.title },
        "the menu bar icon choice \(choice.title) is in Menu bar icon")
      XCTAssertNotNil(row.action, "\(choice.title) is clickable")
    }
    XCTAssertEqual(
      iconMenu.items.filter { $0.state == .on }.count, 1,
      "the menu bar icon rows are a radio: exactly one is checked")
    XCTAssertTrue(
      optionsMenu.items.contains { $0.title == SkinOptionAction.resetAvatarPosition.title },
      "the notched skin's reset action is in Skin options")
    XCTAssertFalse(
      skinMenu.items.contains { $0.title == SkinOptionAction.resetAvatarPosition.title },
      "the skin option action is not inside the Skin submenu")
  }
}

private let repoRootForMenuBarLayout = URL(fileURLWithPath: #filePath)
  .deletingLastPathComponent()
  .deletingLastPathComponent()
  .deletingLastPathComponent()
  .deletingLastPathComponent()
  .deletingLastPathComponent()
  .deletingLastPathComponent()
  .deletingLastPathComponent()
