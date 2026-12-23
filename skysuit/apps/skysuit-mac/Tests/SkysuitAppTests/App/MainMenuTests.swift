import AppKit
import XCTest
@testable import SkysuitApp

/// ⌘V / Ctrl+V did nothing in the New agent page's API-key field because the app
/// had no main menu — no Edit menu, hence no Paste key equivalent to route to the focused field.
final class MainMenuTests: XCTestCase {
  private func submenu(_ menu: NSMenu, titled title: String) -> NSMenu? {
    menu.items.compactMap(\.submenu).first { $0.title == title }
  }

  private func item(_ menu: NSMenu, key: String) -> NSMenuItem? {
    menu.items.first { $0.keyEquivalent == key }
  }

  func testTheMainMenuCarriesAnEditMenuWithPasteCopyCutSelectAll() {
    let main = SkysuitMainMenu.build()
    guard let edit = submenu(main, titled: "Edit") else {
      return XCTFail("no Edit submenu in the main menu")
    }
    guard let paste = item(edit, key: "v") else { return XCTFail("no Paste item (⌘V)") }
    XCTAssertEqual(paste.action, #selector(NSText.paste(_:)), "Paste sends paste: to the first responder")
    XCTAssertNil(paste.target, "no explicit target — the responder chain (the focused field) handles it")
    XCTAssertEqual(paste.keyEquivalentModifierMask, [.command])
    XCTAssertNotNil(item(edit, key: "c")?.action)
    XCTAssertEqual(item(edit, key: "c")?.action, #selector(NSText.copy(_:)))
    XCTAssertEqual(item(edit, key: "x")?.action, #selector(NSText.cut(_:)))
    XCTAssertEqual(item(edit, key: "a")?.action, #selector(NSText.selectAll(_:)))
    XCTAssertNotNil(item(edit, key: "z"), "Undo")
  }

  func testTheMainMenuCarriesTheApplicationMenu() {
    let main = SkysuitMainMenu.build()
    guard let app = main.items.first?.submenu else { return XCTFail("no application submenu") }
    XCTAssertEqual(item(app, key: "q")?.action, #selector(NSApplication.terminate(_:)))
    XCTAssertEqual(item(app, key: "h")?.action, #selector(NSApplication.hide(_:)))
  }
}
