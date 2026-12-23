import Foundation

/// The menubar icon popup's structure.
///
/// The popup is assembled by `AppController.buildStatusMenu()`, which walks `topLevel` in
/// order — this enum is the ONE place the order is written down, so a test can assert it.
///
/// The order is the skysuit-menubar layout: seven sections, hairline-separated —
///
///   AGENT                 the agent toggle + `Switch to` submenu
///   CONTROL               Active listening · STOP · Disable skysuit
///   SKIN                  Skin ▸ · Skin options ▸ (Menu bar icon ▸ · reset avatar position)
///   VIEW                  Avatar · clean view · what the agent sees · Webcam ▸ · Layers ▸ · Workbar
///   DEBUG                 Debug view · Timings
///   WINDOWS / SETTINGS    Chat… · Settings ▸ (Settings… · Permissions… · Agents… · Audio ▸)
///   ABOUT & FEEDBACK      Feedback ▸ · Request assistance… · Assist another Mac… · About · Quit
///
/// Every toggle is ONE row with a checkmark (`state`): the Show/Hide pairs of the old menu
/// (overlay demo, drawing layer, debug view) are folded into single toggles.
enum MenuBarLayout {
  /// One top-level row of the menubar icon popup.
  enum TopLevel: Equatable {
    case version
    case separator
    case agent
    case switchAgent
    case mute
    case stop
    case disable
    case skin
    case skinOptions
    case avatar
    case cleanMode
    case agentView
    case webcam
    case layers
    case workbar
    case debugView
    case timings
    case chat
    case settings
    case feedback
    case assistRequest
    case assistAnother
    case about
    case quit
  }

  static let topLevel: [TopLevel] = [
    .version,
    .separator,
    .agent,
    .switchAgent,
    .separator,
    .mute,
    .stop,
    .disable,
    .separator,
    .skin,
    .skinOptions,
    .separator,
    .avatar,
    .cleanMode,
    .agentView,
    .webcam,
    .layers,
    .workbar,
    .separator,
    .debugView,
    .timings,
    .separator,
    .chat,
    .settings,
    .separator,
    .feedback,
    .assistRequest,
    .assistAnother,
    .about,
    .quit,
  ]

  /// Inside the Skin submenu, in order: the skins list, the Mixes submenu, Reload.
  enum SkinEntry: Equatable {
    case skins
    case mixes
    case reload
  }

  static let skinSubmenu: [SkinEntry] = [.skins, .mixes, .reload]

  /// The title of the submenu that holds the mix rows inside the Skin submenu.
  static let mixesTitle = "Mixes"

  /// The title of the top-level submenu that holds the skin-specific options.
  static let skinOptionsTitle = "Skin options"

  /// Inside Skin options: the menu-bar icon radio submenu, the active skin's own actions.
  static let menuBarIconTitle = "Menu bar icon"

  /// The VIEW submenus: the webcam rows and every show/hide layer toggle.
  static let webcamTitle = "Webcam"
  static let layersTitle = "Layers"

  /// The WINDOWS / SETTINGS block: the Settings submenu and its nested Audio submenu.
  static let settingsTitle = "Settings"
  static let audioTitle = "Audio"

  /// The ABOUT & FEEDBACK block: the Feedback submenu (send feedback · report a bug).
  static let feedbackTitle = "Feedback"
}
