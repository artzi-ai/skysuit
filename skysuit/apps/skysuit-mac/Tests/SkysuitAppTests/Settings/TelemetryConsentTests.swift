import XCTest
@testable import SkysuitApp

final class TelemetryConsentTests: XCTestCase {
  // remove "(opt in)" from the consent wording.
  func testCheckboxAsksForConsentWithoutTheOptInParenthesis() {
    XCTAssertEqual(TelemetryConsent.checkbox, "Help us understand usage by sending usage statistics")
    XCTAssertFalse(TelemetryConsent.checkbox.lowercased().contains("opt in"), "no '(opt in)' parenthesis")
    XCTAssertFalse(TelemetryConsent.checkbox.contains("("), TelemetryConsent.checkbox)
  }

  // under the main title — what is NOT shared and what IS sent.
  func testPromiseStatesWhatIsNotSharedAndWhatIsSent() {
    let p = TelemetryConsent.promise
    XCTAssertTrue(p.contains("No personal details or identifying information is shared"), p)
    XCTAssertTrue(p.lowercased().contains("no conversation logs"), p)
    XCTAssertTrue(p.lowercased().contains("no screenshots"), p)
    XCTAssertTrue(p.contains("usage statistics"), p)
    XCTAssertTrue(p.contains("device specs"), p)
  }

  func testPaneLeadAlsoDropsTheOptInWording() {
    XCTAssertFalse(TelemetryConsent.paneLead.lowercased().contains("opt in"), TelemetryConsent.paneLead)
    XCTAssertTrue(TelemetryConsent.paneLead.contains("off by default"), TelemetryConsent.paneLead)
    XCTAssertTrue(TelemetryConsent.paneLead.contains("device specs"), TelemetryConsent.paneLead)
  }

  func testStatusLineTracksTheToggle() {
    XCTAssertEqual(TelemetryConsent.status(on: false), "Off — usage statistics off; install ping only")
    XCTAssertTrue(TelemetryConsent.status(on: true).contains("anonymous usage statistics"))
  }

  // the copy says an install ping is always sent, even with usage statistics off.
  func testCopyDisclosesTheAlwaysOnInstallPing() {
    for text in [TelemetryConsent.promise, TelemetryConsent.paneLead, TelemetryConsent.installPing] {
      XCTAssertTrue(text.lowercased().contains("install ping"), text)
    }
    XCTAssertTrue(TelemetryConsent.installPing.contains("screen resolution"), TelemetryConsent.installPing)
    XCTAssertTrue(TelemetryConsent.installPing.contains("macOS version"), TelemetryConsent.installPing)
    XCTAssertTrue(TelemetryConsent.paneLead.contains("regardless of this setting"), TelemetryConsent.paneLead)
    XCTAssertFalse(TelemetryConsent.status(on: false).lowercased().contains("nothing"), "off no longer claims nothing is sent")
  }
}
