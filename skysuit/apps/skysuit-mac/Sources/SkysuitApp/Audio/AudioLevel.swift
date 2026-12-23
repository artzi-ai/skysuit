import Foundation
import AVFoundation

struct AudioLevelFeed: Codable {
  let at: String
  let level: Double
  let sourceId: String?
}

final class LevelController {
  let root: URL
  private let log: (String) -> Void
  private var watcher: FSWatcher?
  private(set) var level: Double = 0
  private var writtenAt: Date?
  private var wasLive = false
  var onChange: ((Double) -> Void)?

  init(root: URL, log: @escaping (String) -> Void = { _ in }) {
    self.root = root
    self.log = log
  }

  static func audioDir(root: URL) -> URL {
    SkysuitPaths.dataDir(root: root).appendingPathComponent("audio", isDirectory: true)
  }

  var dir: URL { LevelController.audioDir(root: root) }
  var file: URL { dir.appendingPathComponent("level.json") }

  func current(maxAge: TimeInterval = 1.5) -> Double {
    guard let at = writtenAt, Date().timeIntervalSince(at) <= maxAge else { return 0 }
    return level
  }

  func reload() {
    guard let data = try? Data(contentsOf: file) else { return }
    guard let feed = try? JSONDecoder().decode(AudioLevelFeed.self, from: data) else { return }
    let mtime = (try? FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate]) as? Date
    level = max(0, min(1, feed.level))
    writtenAt = mtime ?? Date()
    let live = level > 0.05
    if live != wasLive {
      wasLive = live
      log(String(format: "level feed: %@ (%.2f)", live ? "live" : "silence", level))
    }
    onChange?(level)
  }

  func startWatching() {
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    watcher = FSWatcher(paths: [dir.path]) { [weak self] in self?.reload() }
    reload()
  }

  func stopWatching() {
    watcher?.stop()
    watcher = nil
  }
}

enum MicLevelMath {
  static func level(fromMono samples: [Float]) -> Double {
    guard !samples.isEmpty else { return 0 }
    var sum = 0.0
    for s in samples {
      let v = Double(s)
      sum += v * v
    }
    let rms = (sum / Double(samples.count)).squareRoot()
    let db = 20 * log10(max(rms, 1e-7))
    return max(0, min(1, (db + 55) / 45))
  }

  static func smoothed(current: Double, next: Double) -> Double {
    next > current ? next : current * 0.85 + next * 0.15
  }
}
