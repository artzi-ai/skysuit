import AppKit
import CoreGraphics
import Foundation
import ScreenCaptureKit

final class LiveScreenController {
  let root: URL
  private let log: (String) -> Void
  private let intervalMs: Int
  var excludedWindowNumbers: () -> [Int] = { [] }
  var onFrame: ((CGImage, Date) -> Void)?

  private var task: Task<Void, Never>?

  init(root: URL, intervalMs: Int = 1000, log: @escaping (String) -> Void = { _ in }) {
    self.root = root
    self.intervalMs = max(100, intervalMs)
    self.log = log
  }

  var dir: URL { AgentStatusFile.dataDir(root: root) }

  func start() {
    guard task == nil else { return }
    guard CGPreflightScreenCaptureAccess() else {
      let reason = "screen recording permission is not granted"
      ScreenLiveStatus.writeError(dir: dir, error: reason)
      log("live screen: \(reason) — the WHAT I SEE panel cannot show the desktop")
      return
    }
    guard #available(macOS 14.0, *) else {
      let reason = "ScreenCaptureKit screenshots need macOS 14 or newer"
      ScreenLiveStatus.writeError(dir: dir, error: reason)
      log("live screen: \(reason)")
      return
    }
    log("live screen: capturing the display every \(intervalMs) ms")
    task = Task.detached(priority: .utility) { [weak self] in
      while let self, !Task.isCancelled {
        if #available(macOS 14.0, *) {
          await self.captureOnce()
        }
        try? await Task.sleep(nanoseconds: UInt64(self.intervalMs) * 1_000_000)
      }
    }
  }

  func stop() {
    task?.cancel()
    task = nil
  }

  @available(macOS 14.0, *)
  func captureOnce() async {
    do {
      let content = try await SCShareableContent.excludingDesktopWindows(
        false, onScreenWindowsOnly: true)
      guard
        let display = content.displays.first(where: { $0.displayID == CGMainDisplayID() })
          ?? content.displays.first
      else {
        ScreenLiveStatus.writeError(dir: dir, error: "ScreenCaptureKit returned no displays")
        return
      }
      let excluded = Set(excludedWindowNumbers())
      let windows = content.windows.filter { excluded.contains(Int($0.windowID)) }
      let filter = SCContentFilter(display: display, excludingWindows: windows)
      let config = SCStreamConfiguration()
      config.width = display.width
      config.height = display.height
      config.showsCursor = false
      config.captureResolution = .best
      let image = try await SCScreenshotManager.captureImage(
        contentFilter: filter, configuration: config)
      guard !Task.isCancelled else { return }
      let now = Date()
      ScreenLiveStatus.write(dir: dir, width: image.width, height: image.height, at: now)
      DispatchQueue.main.async { [weak self] in self?.onFrame?(image, now) }
    } catch {
      let message = error.localizedDescription
      ScreenLiveStatus.writeError(dir: dir, error: message)
      log("live screen: capture failed — \(message)")
    }
  }
}

final class VisionGate {
  static let shared = VisionGate()

  private(set) var visible: Bool = true
  private(set) var enabled: Bool = true
  /// The ACTIVE LISTENING master: off ⇒ the screen capture stops
  /// whatever this preference says; the preference is kept as it was.
  private(set) var listening: Bool = true

  var active: Bool { listening && visible && enabled }

  private var listeners: [() -> Void] = []

  func setVisible(_ visible: Bool) {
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

struct ScreenLiveStatus: Codable, Equatable {
  static let fileName = "screen-live.json"
  let at: String
  let width: Int
  let height: Int
  let error: String?

  var instant: Date? { ISODate.parse(at) }
  var ok: Bool { error == nil && width > 0 && height > 0 }

  static func path(in dir: URL) -> URL { dir.appendingPathComponent(fileName) }

  static func write(dir: URL, width: Int, height: Int, at: Date = Date()) {
    write(ScreenLiveStatus(at: ISODate.string(at), width: width, height: height, error: nil), dir: dir)
  }

  static func writeError(dir: URL, error: String) {
    write(ScreenLiveStatus(at: ISODate.string(Date()), width: 0, height: 0, error: error), dir: dir)
  }

  static func writeOff(dir: URL) {
    write(ScreenLiveStatus(at: ISODate.string(Date()), width: 0, height: 0, error: "capture stopped (vision off)"), dir: dir)
  }

  private static func write(_ status: ScreenLiveStatus, dir: URL) {
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    guard let data = try? JSONEncoder().encode(status) else { return }
    try? data.write(to: path(in: dir), options: .atomic)
  }

  static func read(dir: URL) -> ScreenLiveStatus? {
    guard let data = try? Data(contentsOf: path(in: dir)) else { return nil }
    return try? JSONDecoder().decode(ScreenLiveStatus.self, from: data)
  }
}
