import AppKit

/// The app's main menu bar.
///
/// Why it was broken: Skysuit is a menu-bar (status item) app — its only NSMenu was the status
/// item's own popup, and `NSApp.mainMenu` was never set. AppKit does not paste by itself: ⌘V
/// (Cut / Copy / Paste / Select All / Undo) is a *menu key equivalent* that travels the
/// responder chain only when a main-menu item with that equivalent exists. With no Edit menu
/// the shortcut never reaches the focused NSTextField / NSSecureTextField, so typing worked
/// and paste did not.
///
/// This builds a minimal standard menu: the application menu (About / Hide / Quit) and the
/// Edit menu (Undo, Redo, Cut, Copy, Paste, Select All), each action aimed at the first
/// responder (`target == nil`). It is installed once at launch; the items are never shown
/// unless the app has a menu bar (activation policy `.regular`, which it sets).
enum SkysuitMainMenu {
  static func build(appName: String = "Skysuit") -> NSMenu {
    let main = NSMenu()

    // Application menu — the standard first submenu: About / Hide / Quit.
    let appItem = NSMenuItem()
    let appMenu = NSMenu(title: appName)
    appMenu.addItem(
      withTitle: "About \(appName)",
      action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
    appMenu.addItem(.separator())
    appMenu.addItem(
      withTitle: "Hide \(appName)", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
    appMenu.addItem(.separator())
    appMenu.addItem(
      withTitle: "Quit \(appName)", action: #selector(NSApplication.terminate(_:)),
      keyEquivalent: "q")
    appItem.submenu = appMenu
    main.addItem(appItem)

    // Edit menu — the key equivalents the text fields (New agent API key, chat, feedback, …)
    // receive through the responder chain.
    let editItem = NSMenuItem(title: "Edit", action: nil, keyEquivalent: "")
    let edit = NSMenu(title: "Edit")
    let undo = edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
    undo.keyEquivalentModifierMask = [.command]
    let redo = edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "z")
    redo.keyEquivalentModifierMask = [.command, .shift]
    edit.addItem(.separator())
    edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
    edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
    edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
    edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
    editItem.submenu = edit
    main.addItem(editItem)

    return main
  }

  /// Install the menu as the app's main menu (called once from `applicationDidFinishLaunching`).
  static func install() {
    NSApp.mainMenu = build()
  }
}
