import XCTest
@testable import SkysuitApp

final class SettingsScreenTests: XCTestCase {
  private func tempDir() -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("settings-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
  }

  func testPanesAreTheSettingsPanesWithTitlesAndSymbols() {
    XCTAssertEqual(
      SettingsPane.allCases.map(\.rawValue),
      ["welcome", "apiKeys", "model", "agents", "skins", "avatar", "permissions", "telemetry", "echoTests", "support", "about"])
    XCTAssertEqual(
      SettingsPane.allCases.map(\.title),
      ["Welcome", "API Keys", "Model", "Agents", "Skins", "Avatar", "Permissions", "Telemetry", "Echo tests", "Support", "About"])
    for pane in SettingsPane.allCases {
      XCTAssertFalse(pane.symbolName.isEmpty)
    }
  }

  func testApiKeyKindsAreTheProviderKeysTheAppReads() {
    XCTAssertEqual(
      ApiKeyKind.allCases.map(\.rawValue),
      ["OPENROUTER_API_KEY", "GEMINI_API_KEY", "OPENAI_API_KEY", "ANTHROPIC_API_KEY"])
    XCTAssertEqual(ApiKeyKind.openRouter.keyURL.scheme, "https")
    XCTAssertEqual(ApiKeyKind.gemini.keyURL.scheme, "https")
    XCTAssertEqual(ApiKeyKind.openai.keyURL.scheme, "https")
    XCTAssertEqual(ApiKeyKind.anthropic.keyURL.scheme, "https")
    XCTAssertTrue(ApiKeyKind.openRouter.detail.contains("openrouter.ai/keys"))
    XCTAssertTrue(ApiKeyKind.gemini.detail.contains("aistudio.google.com/apikey"))
    XCTAssertTrue(ApiKeyKind.openai.detail.contains("platform.openai.com/api-keys"))
    XCTAssertTrue(ApiKeyKind.anthropic.detail.contains("console.anthropic.com/settings/keys"))
  }

  func testMaskNeverShowsTheWholeKey() {
    let key = "sk-or-v1-0123456789abcdef"
    let masked = ApiKeyStore.mask(key)
    XCTAssertEqual(masked, "sk-o…cdef")
    XCTAssertFalse(masked.contains(key))
    XCTAssertEqual(ApiKeyStore.mask("short"), "•••••")
    XCTAssertEqual(ApiKeyStore.mask("   "), "")
  }

  func testSavedKeyIsOwnerOnlyAndStatesFollowEnvOverFile() {
    let dir = tempDir()
    XCTAssertEqual(ApiKeyStore.state(of: .openRouter, in: dir, env: [:]), .missing)
    XCTAssertFalse(ApiKeyStore.set(.openRouter, value: "   ", in: dir), "a blank key is refused")
    XCTAssertTrue(ApiKeyStore.set(.openRouter, value: "  sk-or-test-123456  ", in: dir))

    XCTAssertEqual(ApiKeyStore.load(in: dir)["OPENROUTER_API_KEY"], "sk-or-test-123456")
    XCTAssertEqual(ApiKeyStore.state(of: .openRouter, in: dir, env: [:]), .set(masked: "sk-o…3456"))
    XCTAssertEqual(ApiKeyStore.state(of: .gemini, in: dir, env: [:]), .missing)

    let attrs = try? FileManager.default.attributesOfItem(atPath: ApiKeyStore.fileURL(in: dir).path)
    XCTAssertEqual((attrs?[.posixPermissions] as? NSNumber)?.intValue, 0o600)

    let envState = ApiKeyStore.state(of: .openRouter, in: dir, env: ["OPENROUTER_API_KEY": "sk-or-env-999999"])
    XCTAssertEqual(envState, .environment(masked: "sk-o…9999"))

    XCTAssertTrue(ApiKeyStore.remove(.openRouter, in: dir))
    XCTAssertEqual(ApiKeyStore.state(of: .openRouter, in: dir, env: [:]), .missing)
  }

  func testModelConfigWriteKeepsOtherFieldsAndSwitchesProvider() {
    let root = tempDir()
    let configDir = root.appendingPathComponent("config")
    try? FileManager.default.createDirectory(at: configDir, withIntermediateDirectories: true)
    try? """
    {
      "preset": "local",
      "model": { "provider": "local", "model": "qwen2.5:7b-instruct", "baseUrl": "http://127.0.0.1:11434/v1", "vision": true },
      "audio": { "diarization": true }
    }
    """.write(to: configDir.appendingPathComponent("skysuit.config.json"), atomically: true, encoding: .utf8)

    XCTAssertEqual(SettingsConfigStore.read(root: root).preset, .local)

    XCTAssertTrue(
      SettingsConfigStore.write(provider: .openrouter, model: "openrouter/auto", baseUrl: "http://ignored", root: root))
    var obj = (try? JSONSerialization.jsonObject(
      with: Data(contentsOf: configDir.appendingPathComponent("skysuit.config.json")))) as? [String: Any]
    XCTAssertEqual(obj?["preset"] as? String, "openrouter")
    let model = obj?["model"] as? [String: Any]
    XCTAssertEqual(model?["provider"] as? String, "openrouter")
    XCTAssertEqual(model?["model"] as? String, "openrouter/auto")
    XCTAssertNil(model?["baseUrl"], "a cloud provider carries no local baseUrl")
    XCTAssertEqual(model?["vision"] as? Bool, true, "other model fields survive")
    XCTAssertNotNil(obj?["audio"], "other config sections survive")
    XCTAssertEqual(SettingsConfigStore.read(root: root).summary, "OpenRouter · openrouter/auto")

    XCTAssertTrue(SettingsConfigStore.write(provider: .local, model: "  ", baseUrl: "", root: root))
    let local = SettingsConfigStore.read(root: root)
    XCTAssertEqual(local.preset, .local)
    XCTAssertEqual(local.model, ModelProviderPreset.local.defaultModel, "an empty model falls back to the preset default")
    XCTAssertEqual(local.baseUrl, ModelProviderPreset.local.defaultBaseURL)
  }

  func testProviderPresetsMatchTheTSPresets() {
    XCTAssertEqual(ModelProviderPreset.local.defaultModel, "qwen2.5:7b-instruct")
    XCTAssertEqual(ModelProviderPreset.local.defaultBaseURL, "http://127.0.0.1:11434/v1")
    XCTAssertEqual(ModelProviderPreset.openrouter.defaultModel, "openrouter/auto")
    XCTAssertEqual(ModelProviderPreset.gemini.defaultModel, "gemini-2.5-flash")
    XCTAssertEqual(ModelProviderPreset.openai.defaultModel, "gpt-5.4")
    XCTAssertEqual(ModelProviderPreset.anthropic.defaultModel, "claude-sonnet-5-5")
    XCTAssertNil(ModelProviderPreset.local.apiKey)
    XCTAssertEqual(ModelProviderPreset.openrouter.apiKey, .openRouter)
    XCTAssertEqual(ModelProviderPreset.gemini.apiKey, .gemini)
    XCTAssertEqual(ModelProviderPreset.openai.apiKey, .openai)
    XCTAssertEqual(ModelProviderPreset.anthropic.apiKey, .anthropic)
    XCTAssertEqual(ModelProviderPreset.anthropic.title, "Anthropic Claude")
  }

  func testEnsureLocalDriverWritesTheBundledScreenAdapterAndVision() {
    let prior = ProcessInfo.processInfo.environment["SKYSUIT_HOME"]
    setenv("SKYSUIT_HOME", tempDir().path, 1)
    defer { if let prior { setenv("SKYSUIT_HOME", prior, 1) } else { unsetenv("SKYSUIT_HOME") } }
    let root = tempDir()
    let url = root.appendingPathComponent("config/skysuit.config.json")

    // no screen-mac plugin ⇒ nothing to point at, no file written
    XCTAssertFalse(SettingsConfigStore.ensureLocalDriver(root: root))
    XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))

    // the plugin bundled under <root>/plugins (Contents/Resources/plugins in the DMG) ⇒ the
    // host's default "null" adapter is replaced and screenshots are handed to the model
    let pluginDir = root.appendingPathComponent("plugins/screen-mac")
    try? FileManager.default.createDirectory(at: pluginDir, withIntermediateDirectories: true)
    try? "{\"id\":\"screen-mac\"}".write(
      to: pluginDir.appendingPathComponent("plugin.json"), atomically: true, encoding: .utf8)
    XCTAssertTrue(SettingsConfigStore.ensureLocalDriver(root: root))
    var obj = (try? JSONSerialization.jsonObject(with: Data(contentsOf: url))) as? [String: Any]
    XCTAssertEqual((obj?["driver"] as? [String: Any])?["adapter"] as? String, "screen-mac")
    XCTAssertEqual((obj?["model"] as? [String: Any])?["vision"] as? Bool, true)

    // idempotent: a second call finds nothing to change (no config mtime churn ⇒ no host restart)
    XCTAssertFalse(SettingsConfigStore.ensureLocalDriver(root: root))

    // an adapter the user chose is never overridden; an explicit "null" is
    let chosen = tempDir()
    let chosenPlugin = chosen.appendingPathComponent("plugins/screen-mac")
    try? FileManager.default.createDirectory(at: chosenPlugin, withIntermediateDirectories: true)
    try? "{}".write(to: chosenPlugin.appendingPathComponent("plugin.json"), atomically: true, encoding: .utf8)
    let chosenURL = chosen.appendingPathComponent("config/skysuit.config.json")
    try? FileManager.default.createDirectory(
      at: chosenURL.deletingLastPathComponent(), withIntermediateDirectories: true)
    try? "{\"driver\":{\"adapter\":\"my-driver\"},\"model\":{\"vision\":true}}".write(
      to: chosenURL, atomically: true, encoding: .utf8)
    XCTAssertFalse(SettingsConfigStore.ensureLocalDriver(root: chosen))
    obj = (try? JSONSerialization.jsonObject(with: Data(contentsOf: chosenURL))) as? [String: Any]
    XCTAssertEqual((obj?["driver"] as? [String: Any])?["adapter"] as? String, "my-driver")
    try? "{\"driver\":{\"adapter\":\"null\"}}".write(
      to: chosenURL, atomically: true, encoding: .utf8)
    XCTAssertTrue(SettingsConfigStore.ensureLocalDriver(root: chosen))
    obj = (try? JSONSerialization.jsonObject(with: Data(contentsOf: chosenURL))) as? [String: Any]
    XCTAssertEqual((obj?["driver"] as? [String: Any])?["adapter"] as? String, "screen-mac")
    XCTAssertEqual((obj?["model"] as? [String: Any])?["vision"] as? Bool, true)
  }

  func testIntroMarkerIsItsOwnFileSeparateFromPermissions() {
    let dir = tempDir()
    XCTAssertFalse(SettingsFirstRun.hasShown(in: dir))
    XCTAssertEqual(SettingsFirstRun.fileName, "settings-intro-shown.json")
    XCTAssertNotEqual(SettingsFirstRun.fileName, PermissionsFirstRun.fileName)
    XCTAssertTrue(SettingsFirstRun.markShown(in: dir))
    XCTAssertTrue(SettingsFirstRun.hasShown(in: dir))
    XCTAssertFalse(PermissionsFirstRun.hasShown(in: dir), "showing the settings intro does not mark permissions")
  }

  /// a settings card must follow a light/dark switch. Its layer colour is
  /// re-resolved in updateLayer on the effective-appearance change — a one-time
  /// `controlBackgroundColor.cgColor` at pane build left the card dark on a light window.
  func testASettingsCardFollowsALightDarkSwitch() {
    _ = NSApplication.shared
    let card = settingsCard(NSView())
    card.frame = NSRect(x: 0, y: 0, width: 200, height: 100)
    let host = NSView(frame: card.frame)
    host.addSubview(card)

    func cardFill() -> NSColor? {
      card.needsDisplay = true
      card.displayIfNeeded()
      guard let cg = card.layer?.backgroundColor else { return nil }
      return NSColor(cgColor: cg)?.usingColorSpace(.sRGB)
    }

    host.appearance = NSAppearance(named: .aqua)
    let light = cardFill()
    host.appearance = NSAppearance(named: .darkAqua)
    let dark = cardFill()
    XCTAssertNotNil(light)
    XCTAssertNotNil(dark)
    let lightLum = (light?.redComponent ?? 0) + (light?.greenComponent ?? 0) + (light?.blueComponent ?? 0)
    let darkLum = (dark?.redComponent ?? 0) + (dark?.greenComponent ?? 0) + (dark?.blueComponent ?? 0)
    XCTAssertGreaterThan(lightLum - darkLum, 0.9, "the card must repaint light in aqua and dark in darkAqua")
  }
}
