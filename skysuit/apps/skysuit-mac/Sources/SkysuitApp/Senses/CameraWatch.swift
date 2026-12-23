import AVFoundation
import Foundation

final class WebcamGate {
  static let shared = WebcamGate()

  private(set) var visible: Bool = true
  private(set) var enabled: Bool = true
  /// The ACTIVE LISTENING master: off ⇒ the
  /// camera stops whatever this preference says; the preference is kept as it was.
  private(set) var listening: Bool = true

  var active: Bool { listening && visible && enabled }

  private var listeners: [() -> Void] = []

  func set(_ visible: Bool) {
    guard visible != self.visible else { return }
    self.visible = visible
    fire()
  }

  func setEnabled(_ enabled: Bool) {
    guard enabled != self.enabled else { return }
    self.enabled = enabled
    fire()
  }

  func setListening(_ listening: Bool) {
    guard listening != self.listening else { return }
    self.listening = listening
    fire()
  }

  func onChange(_ listener: @escaping () -> Void) {
    listeners.append(listener)
    listener()
  }

  private func fire() {
    for listener in listeners { listener() }
  }
}

/// The webcam PiP's shown state persisted beside the other consent files
/// (`<data>/camera/visible.json`), so the Node camera plugin gates on the SAME
/// state the app does. Symmetric with `CameraToggleState` (enabled.json).
struct CameraVisibleState: Codable, Equatable {
  let visible: Bool
  let at: String?

  static let fileName = "visible.json"
  static func path(cameraDir: URL) -> URL { cameraDir.appendingPathComponent(fileName) }

  static func read(cameraDir: URL) -> CameraVisibleState? {
    guard let data = try? Data(contentsOf: path(cameraDir: cameraDir)) else { return nil }
    return try? JSONDecoder().decode(CameraVisibleState.self, from: data)
  }

  @discardableResult
  static func write(cameraDir: URL, visible: Bool, now: Date = Date()) -> CameraVisibleState {
    let state = CameraVisibleState(visible: visible, at: ISO8601DateFormatter().string(from: now))
    try? FileManager.default.createDirectory(at: cameraDir, withIntermediateDirectories: true)
    if let data = try? JSONEncoder().encode(state) {
      try? data.write(to: path(cameraDir: cameraDir), options: .atomic)
    }
    return state
  }
}

/// THE ONE CAMERA CONSENT CHECK — the Swift half (`observe camera`); the Node
/// plugin `plugins/camera-mac/index.mjs` reads the SAME `camera/enabled.json`
/// for camera.look / camera.presence. The webcam is ITS OWN STREAM: the webcam preference is the whole
/// gate — mute.json is the active-listening master (it stops the MIC) and
/// camera/visible.json is the HUD (view only). Refuses with a reason naming what
/// is off, and FAILS CLOSED when enabled.json is missing or unreadable (an
/// unknown state never means "allowed").
enum CameraConsent {
  static func refusal(in dataDir: URL) -> String? {
    let cameraDir = dataDir.appendingPathComponent("camera", isDirectory: true)
    guard let enabled = CameraToggleState.read(in: cameraDir) else {
      return "the camera consent state is unavailable (camera/enabled.json missing or unreadable) — camera refused"
    }
    if !enabled.enabled { return "the camera is off — turn the webcam on (menu bar → Webcam on)" }
    return nil
  }
}

/// The chosen CAMERA DEVICE — `<data>/camera/device.json` `{ camera: "<name>", at }`
/// (multiple/different cameras as they are available; the names
/// come from `skysuit-camera devices` — built-in, iPhone Continuity, USB).
/// Empty / "auto" ⇒ the helper's own pick (built-in first). The host camera
/// relay's `POST /select` writes this file; the 1 s tick here re-reads it and
/// restarts the watch helper with `--camera <pref>` when it changes.
struct CameraDevicePref: Codable, Equatable {
  let camera: String
  let at: String?

  static let fileName = "device.json"
  static func path(cameraDir: URL) -> URL { cameraDir.appendingPathComponent(fileName) }

  static func read(cameraDir: URL) -> CameraDevicePref? {
    guard let data = try? Data(contentsOf: path(cameraDir: cameraDir)) else { return nil }
    return try? JSONDecoder().decode(CameraDevicePref.self, from: data)
  }
}

final class CameraWatchController {
  let root: URL
  private let log: (String) -> Void
  private var process: Process?
  /// The three inputs the effective camera state is composed from:
  /// the active-listening master, the webcam preference, and the PiP shown.
  private var listening = false
  private var enabled = true
  private var visible = true
  /// The last device pref the watch helper was started with ("" = auto).
  private var devicePref = ""
  private var relayLogged = false
  /// The last reconciled effective state — so a stop is logged only on an on→off edge.
  private var on = false
  private var startedAt: Date?
  private var backoff: TimeInterval = 0
  private var nextTry = Date.distantPast
  private var outHandle: FileHandle?
  private var lastPermission: String?
  /// MULTI-CAM: one helper per OTHER connected camera (slug → process),
  /// each writing `camera/cams/<slug>/latest.png` + `presence.json`.
  private var extras: [String: Process] = [:]
  private var extraNextTry: [String: Date] = [:]
  private var extraBackoff: [String: TimeInterval] = [:]
  private var devicesAt = Date.distantPast
  private var devicesCache: [CameraDeviceInfo] = []
  private var indexSignature = ""

  init(root: URL, log: @escaping (String) -> Void = { _ in }) {
    self.root = root
    self.log = log
    let perm = Self.permissionLabel()
    lastPermission = perm
    log("camera: permission \(perm) (the app is the Camera TCC-granted process)")
  }

  private var helper: URL { root.appendingPathComponent("plugins/camera-mac/bin/skysuit-camera") }
  private var dataDir: URL { AgentStatusFile.dataDir(root: root) }
  private var lensPath: String { dataDir.appendingPathComponent("lens.json").path }
  private var framePath: String { dataDir.appendingPathComponent("camera/latest.png").path }
  private var presencePath: String { dataDir.appendingPathComponent("camera/presence.json").path }
  private var depthPath: String { dataDir.appendingPathComponent("camera/depth.png").path }
  private var depthJSONPath: String { dataDir.appendingPathComponent("camera/depth.json").path }
  private var depthModelPath: String {
    dataDir.appendingPathComponent("depth-models/DepthAnythingV2SmallF16.mlpackage").path
  }
  private var logPath: String { NSHomeDirectory() + "/Library/Logs/skysuit-camera.log" }

  var isRunning: Bool { process?.isRunning == true }
  /// THE CAMERA PREFERENCE IS THE CAPTURE GATE: the
  /// webcam's own switch decides whether the host camera captures, so the VM
  /// buddy (and the host HUD) can see the room while active listening is off.
  /// `listening` and `visible` no longer stop the capture (the per-stream model);
  /// CameraConsent — the capture TOOLS (camera.look / observe camera) —
  /// is unchanged and still refuses while muted.
  var active: Bool { enabled }

  /// The stop reason named when the camera is not effective: the master first,
  /// then the webcam preference, then a hidden window.
  static func stopReason(listening: Bool, enabled: Bool, visible: Bool) -> String {
    if !listening { return "muted — active listening off — camera off" }
    if !enabled { return "webcam off — camera off" }
    return "webcam hidden — camera off"
  }

  func setListening(_ on: Bool) {
    listening = on
    reconcile()
  }

  func setEnabled(_ on: Bool) {
    enabled = on
    reconcile()
  }

  func setVisible(_ on: Bool) {
    visible = on
    reconcile()
  }

  func rebind() {
    stop(reason: nil)
    on = false
    reconcile()
  }

  private func reconcile() {
    guard active else {
      guard on || process != nil else { return }
      on = false
      stop(reason: Self.stopReason(listening: listening, enabled: enabled, visible: visible))
      return
    }
    on = true
    backoff = 0
    nextTry = Date()
    ensure()
  }

  func ensure() {
    guard active else { return }
    // a RELAY camera source feeds the camera dir: the local helper has nothing to
    // capture (the VM has no camera device), so do not spawn it
    if FileManager.default.fileExists(atPath: dataDir.appendingPathComponent("camera/relay.json").path) {
      if !relayLogged {
        relayLogged = true
        log("camera: relay source configured — the local helper is not started")
      }
      return
    }
    // a changed camera/device.json restarts the helper with the new --camera
    let pref = CameraDevicePref.read(cameraDir: dataDir.appendingPathComponent("camera", isDirectory: true))?.camera ?? ""
    let wanted = (pref == "auto") ? "" : pref
    if wanted != devicePref {
      devicePref = wanted
      stop(reason: wanted.isEmpty ? "camera auto — helper restarted" : "camera \(wanted) — helper restarted")
      on = false
      reconcile()
      return
    }
    syncExtras(pref: wanted)
    if let p = process, p.isRunning { return }
    guard Date() >= nextTry else { return }
    let perm = Self.permissionLabel()
    if perm != lastPermission {
      lastPermission = perm
      log("camera: permission \(perm)")
    }
    guard FileManager.default.isExecutableFile(atPath: helper.path) else {
      log("camera: helper not built at \(helper.path) — run the camera-mac build")
      nextTry = Date().addingTimeInterval(60)
      return
    }
    try? FileManager.default.createDirectory(
      at: dataDir.appendingPathComponent("camera", isDirectory: true), withIntermediateDirectories: true)
    let p = Process()
    p.executableURL = helper
    var args = [
      "watch", "--lens", lensPath, "--frame", framePath, "--presence", presencePath,
      "--depth", depthPath, "--depth-json", depthJSONPath, "--depth-every-ms", "900",
      "--model", depthModelPath,
      "--interval-ms", "300", "--frame-every-ms", "1000", "--max-width", "640",
    ]
    if !devicePref.isEmpty { args += ["--camera", devicePref] }
    p.arguments = args
    if !FileManager.default.fileExists(atPath: logPath) {
      FileManager.default.createFile(atPath: logPath, contents: nil)
    }
    let fh = FileHandle(forWritingAtPath: logPath)
    fh?.seekToEndOfFile()
    p.standardOutput = fh ?? FileHandle.nullDevice
    p.standardError = fh ?? FileHandle.nullDevice
    outHandle = fh
    let began = Date()
    startedAt = began
    p.terminationHandler = { [weak self, weak p] _ in
      guard let self else { return }
      try? fh?.close()
      if self.process === p { self.process = nil }
      let status = p?.terminationStatus ?? -1
      let ran = Date().timeIntervalSince(began)
      self.log("camera: helper exited (\(status)) after \(String(format: "%.0f", ran)) s")
      guard self.active else { return }
      if ran >= 10 { self.backoff = 0 }
      self.backoff = min(max(self.backoff * 2, 2), 60)
      self.nextTry = Date().addingTimeInterval(self.backoff)
    }
    do {
      try p.run()
      process = p
      log("camera: on — helper pid \(p.processIdentifier) (webcam preference on\(devicePref.isEmpty ? "" : " · \(devicePref)"))")
    } catch {
      try? fh?.close()
      log("camera: helper failed to start — \(error.localizedDescription)")
      nextTry = Date().addingTimeInterval(10)
    }
  }

  func stop(reason: String?) {
    for (slug, p) in extras {
      if p.isRunning { p.terminate() }
      if let reason { log("camera: extra \(slug) — helper stopped (pid \(p.processIdentifier))") }
    }
    extras.removeAll()
    extraNextTry.removeAll()
    if let p = process {
      process = nil
      if p.isRunning { p.terminate() }
      if let reason { log("camera: \(reason) — helper stopped (pid \(p.processIdentifier))") }
    } else if let reason {
      log("camera: \(reason)")
    }
    if reason != nil { restLens() }
  }

  // MARK: - multi-cam 

  /// Every connected camera other than the primary gets its own watch helper
  /// (`camera/cams/<slug>/latest.png` + `presence.json`), so the relay can serve
  /// each camera's live frame at once. The primary stays on `camera/latest.png`.
  private func syncExtras(pref: String) {
    if Date().timeIntervalSince(devicesAt) >= 3 {
      devicesAt = Date()
      devicesCache = CameraPicker.localDevices()
    }
    let devices = devicesCache
    let primary = CameraWatchPlan.primary(devices: devices, pref: pref)
    let wanted = CameraWatchPlan.extras(devices: devices, pref: pref)
    let wantedSlugs = Set(wanted.map { $0.slug })
    for (slug, p) in extras where !wantedSlugs.contains(slug) {
      extras[slug] = nil
      extraNextTry[slug] = nil
      if p.isRunning { p.terminate() }
      log("camera: extra \(slug) gone — helper stopped")
    }
    for x in wanted {
      if let p = extras[x.slug], p.isRunning { continue }
      guard Date() >= (extraNextTry[x.slug] ?? Date.distantPast) else { continue }
      guard FileManager.default.isExecutableFile(atPath: helper.path) else { continue }
      spawnExtra(x)
    }
    writeCameraIndex(primary: primary, extras: wanted)
  }

  private func spawnExtra(_ x: CameraWatchExtra) {
    let dir = dataDir.appendingPathComponent("camera/cams/\(x.slug)", isDirectory: true)
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let p = Process()
    p.executableURL = helper
    var args = [
      "watch",
      "--lens", dir.appendingPathComponent("lens.json").path,
      "--frame", dir.appendingPathComponent("latest.png").path,
      "--presence", dir.appendingPathComponent("presence.json").path,
      "--interval-ms", "400", "--frame-every-ms", "1000", "--max-width", "480",
    ]
    if let id = x.device.uniqueId, !id.isEmpty {
      args += ["--camera", id]
    } else {
      args += ["--camera", x.device.name]
    }
    p.arguments = args
    if !FileManager.default.fileExists(atPath: logPath) {
      FileManager.default.createFile(atPath: logPath, contents: nil)
    }
    let fh = FileHandle(forWritingAtPath: logPath)
    fh?.seekToEndOfFile()
    p.standardOutput = fh ?? FileHandle.nullDevice
    p.standardError = fh ?? FileHandle.nullDevice
    let began = Date()
    p.terminationHandler = { [weak self, weak p] _ in
      guard let self else { return }
      try? fh?.close()
      guard let p, self.extras[x.slug] === p else { return }
      self.extras[x.slug] = nil
      let ran = Date().timeIntervalSince(began)
      self.log("camera: extra \(x.slug) helper exited (\(p.terminationStatus)) after \(String(format: "%.0f", ran)) s")
      guard self.active else { return }
      let prev = self.extraBackoff[x.slug] ?? 0
      let next = ran >= 10 ? 2 : min(max(prev * 2, 2), 60)
      self.extraBackoff[x.slug] = next
      self.extraNextTry[x.slug] = Date().addingTimeInterval(next)
    }
    do {
      try p.run()
      extras[x.slug] = p
      extraNextTry[x.slug] = nil
      log("camera: extra on — \(x.device.name) → cams/\(x.slug) (helper pid \(p.processIdentifier))")
    } catch {
      try? fh?.close()
      log("camera: extra \(x.slug) helper failed to start — \(error.localizedDescription)")
      extraNextTry[x.slug] = Date().addingTimeInterval(10)
    }
  }

  /// The index the host relay reads (`<data>/camera/cams/index.json`) — written only
  /// when the camera set changes.
  private func writeCameraIndex(primary: CameraDeviceInfo?, extras: [CameraWatchExtra]) {
    var sig = (primary?.uniqueId ?? "") + "|" + (primary?.name ?? "")
    for x in extras { sig += ";\(x.slug)|\(x.device.uniqueId ?? x.device.name)" }
    if sig == indexSignature { return }
    indexSignature = sig
    CameraWatchPlan.writeIndex(
      cameraDir: dataDir.appendingPathComponent("camera", isDirectory: true),
      primary: primary, extras: extras)
  }

  private static func permissionLabel() -> String {
    switch AVCaptureDevice.authorizationStatus(for: .video) {
    case .authorized: return "authorized"
    case .notDetermined: return "notDetermined"
    case .denied: return "denied"
    case .restricted: return "restricted"
    @unknown default: return "unknown"
    }
  }

  private func restLens() {
    let body = "{\"at\":\"\(ISO8601DateFormatter().string(from: Date()))\",\"focus\":0}"
    try? body.write(toFile: lensPath, atomically: true, encoding: .utf8)
  }
}
