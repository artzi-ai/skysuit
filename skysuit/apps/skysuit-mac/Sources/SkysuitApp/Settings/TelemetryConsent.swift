import Foundation

/// The usage-statistics consent copy — on the Welcome pane (first launch, right under the
/// main title) and in Settings → Telemetry.
///
/// Pure strings so the wording can be tested with no UI.
enum TelemetryConsent {
  /// The checkbox title — asks for consent plainly; no "(opt in)" parenthesis.
  static let checkbox = "Help us understand usage by sending usage statistics"

  /// The plain statement under the Welcome main title: what is NOT shared, and what IS sent.
  /// the install ping always goes out on the first launch of each version.
  static let promise =
    "No personal details or identifying information is shared — no conversation logs, no screenshots, nothing you see, hear, type or say. On the first launch of each app version Skysuit always sends a minimal install ping (app version and build, macOS version, chip, screen resolution, anonymous install id) so installs can be counted. If you turn usage statistics on, anonymous usage counts and device specs (app version and build, macOS version, skin) are sent too."

  /// What the always-on install ping carries.
  static let installPing =
    "Install ping (always sent on the first launch of each version): app version + build, macOS version, chip, screen resolution, anonymous install id. No other details." 

  /// One line on where the choice can be changed later.
  static let changeHint = "You can change this any time in Settings → Telemetry."

  /// The Telemetry pane's lead paragraph.
  static let paneLead =
    "Anonymous usage statistics — off by default. When on, Skysuit sends batched counts to https://skysuit.artzi.ai/api/telemetry so we can see how the app is actually used. No personal details or identifying information is shared — no conversation logs, no screenshots, nothing you see, hear, type or say: only usage counts and device specs (app version and build, macOS version, skin). Separately, and regardless of this setting, the first launch of each app version sends a minimal install ping (app version + build, macOS version, chip, screen resolution, anonymous install id) so installs per version can be counted."

  /// The Welcome card's status line.
  static func status(on: Bool) -> String {
    on ? "On — anonymous usage statistics are sent" : "Off — usage statistics off; install ping only"
  }
}
