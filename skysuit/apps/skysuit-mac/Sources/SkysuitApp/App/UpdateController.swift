import AppKit
import Foundation

/// The over-the-air update controller: checks the manifest (on launch, every 6 h
/// and on demand), holds the available update, downloads + verifies + stages the
/// DMG, and hands the swap to the detached helper before quitting.
///
/// Fail-safe: an unreachable or malformed manifest leaves the app as it is; a bad
/// download, wrong sha256 or unverifiable bundle touches nothing.
final class UpdateController {
  enum Status: Equatable {
    case idle
    case checking
    case upToDate
    case downloading(Double)
    case verifying
    case installing
    case failed(String)
  }

  let manifestURL: URL
  let currentVersion: String
  let currentBuild: String
  let base: String
  private let session: URLSession
  private let checkInterval: TimeInterval
  private let log: (String) -> Void

  private(set) var available: UpdateManifest?
  private(set) var status: Status = .idle
  private(set) var lastError: String?
  var onChange: (() -> Void)?

  private var checkInFlight = false
  private var installInFlight = false
  private var timer: Timer?
  private var downloader: UpdateDownloader?

  init(
    manifestURL: URL = UpdateCheck.manifestURL(),
    currentVersion: String = BuildInfo.version,
    currentBuild: String = BuildInfo.build,
    base: String = UpdateManifest.defaultBase,
    session: URLSession = .shared,
    checkInterval: TimeInterval = 6 * 3600,
    log: @escaping (String) -> Void = { _ in }
  ) {
    self.manifestURL = manifestURL
    self.currentVersion = currentVersion
    self.currentBuild = currentBuild
    self.base = base
    self.session = session
    self.checkInterval = checkInterval
    self.log = log
  }

  var isInstalling: Bool { installInFlight }

  var stateName: String {
    switch status {
    case .idle: return available == nil ? "idle" : "available"
    case .checking: return "checking"
    case .upToDate: return "upToDate"
    case .downloading: return "downloading"
    case .verifying: return "verifying"
    case .installing: return "installing"
    case .failed: return "failed"
    }
  }

  private func setStatus(_ next: Status) {
    if status != next {
      status = next
      onChange?()
    }
  }

  /// Start the launch check (a few seconds after start-up, so it never races the
  /// first paint) and the ~6 h repeat.
  func startAutoChecks(launchDelay: TimeInterval = 4) {
    DispatchQueue.main.asyncAfter(deadline: .now() + launchDelay) { [weak self] in
      self?.check()
    }
    let t = Timer(timeInterval: checkInterval, repeats: true) { [weak self] _ in self?.check() }
    RunLoop.main.add(t, forMode: .common)
    timer = t
  }

  func stopAutoChecks() {
    timer?.invalidate()
    timer = nil
  }

  /// GET the manifest and compare builds. `completion(nil, nil)` = up to date;
  /// `(manifest, nil)` = update available; `(nil, error)` = the check itself failed.
  func check(completion: ((UpdateManifest?, String?) -> Void)? = nil) {
    if checkInFlight {
      completion?(available, nil)
      return
    }
    guard !installInFlight else {
      completion?(available, nil)
      return
    }
    checkInFlight = true
    if available == nil { setStatus(.checking) }
    var request = URLRequest(url: manifestURL)
    request.cachePolicy = .reloadIgnoringLocalCacheData
    request.timeoutInterval = 15
    request.setValue("Skysuit/\(currentVersion) (\(currentBuild))", forHTTPHeaderField: "User-Agent")
    session.dataTask(with: request) { [weak self] data, response, error in
      guard let self else { return }
      DispatchQueue.main.async {
        self.checkInFlight = false
        if let error {
          let message = "could not reach the update server — \(error.localizedDescription)"
          self.log("update: check failed — \(error.localizedDescription)")
          self.recordFailure(message)
          completion?(self.available, message)
          return
        }
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
          let message = "the update server answered HTTP \(http.statusCode)"
          self.log("update: check — HTTP \(http.statusCode)")
          self.recordFailure(message)
          completion?(self.available, message)
          return
        }
        do {
          let manifest = try UpdateCheck.parse(data ?? Data())
          if UpdateCheck.isNewer(manifest, thanBuild: self.currentBuild) {
            self.available = manifest
            self.lastError = nil
            self.setStatus(.idle)
            self.log("update: available — \(manifest.display)")
            completion?(manifest, nil)
          } else {
            self.available = nil
            self.lastError = nil
            self.setStatus(.upToDate)
            self.log("update: up to date (\(self.currentVersion) build \(self.currentBuild))")
            completion?(nil, nil)
          }
        } catch {
          let message = "\(error)"
          self.log("update: bad manifest — \(message)")
          self.recordFailure(message)
          completion?(self.available, message)
        }
      }
    }.resume()
  }

  private func recordFailure(_ message: String) {
    lastError = message
    if available == nil { setStatus(.failed(message)) }
    onChange?()
  }

  /// Download, verify, stage, then launch the swap helper and quit. The whole
  /// pipeline runs off the main thread; progress lands in `status`.
  func install(_ manifest: UpdateManifest) {
    guard !installInFlight else {
      log("update: an install is already in progress")
      return
    }
    guard let dmgURL = manifest.dmgURL(base: base) else {
      fail("the manifest names no usable DMG url")
      return
    }
    installInFlight = true
    lastError = nil
    setStatus(.downloading(0))
    log("update: downloading \(dmgURL.absoluteString)")
    let updateDir = UpdateInstaller.updateDir()
    do {
      try FileManager.default.createDirectory(at: updateDir, withIntermediateDirectories: true)
    } catch {
      installInFlight = false
      fail("could not create \(updateDir.path) — \(error)")
      return
    }
    let dest = updateDir.appendingPathComponent("Skysuit-\(manifest.version).dmg")
    try? FileManager.default.removeItem(at: dest)

    let downloader = UpdateDownloader(url: dmgURL, destination: dest) { [weak self] fraction in
      DispatchQueue.main.async {
        guard let self, self.installInFlight else { return }
        // the last percent is reserved for verifying/staging
        self.setStatus(.downloading(min(0.99, max(0, fraction))))
      }
    } completion: { [weak self] result in
      DispatchQueue.main.async {
        guard let self else { return }
        switch result {
        case .failure(let error):
          self.installInFlight = false
          self.fail("download failed — \(error.localizedDescription)")
        case .success(let file):
          self.verifyAndStage(downloaded: file, manifest: manifest, updateDir: updateDir)
        }
      }
    }
    self.downloader = downloader
    downloader.start()
  }

  private func verifyAndStage(downloaded: URL, manifest: UpdateManifest, updateDir: URL) {
    setStatus(.verifying)
    DispatchQueue.global(qos: .userInitiated).async { [weak self] in
      do {
        let attrs = try FileManager.default.attributesOfItem(atPath: downloaded.path)
        let size = (attrs[.size] as? NSNumber)?.intValue ?? -1
        if let expected = manifest.size, expected > 0, size != expected {
          throw UpdateInstallError.bad("size mismatch — got \(size) bytes, the manifest says \(expected)")
        }
        let sha = try UpdateInstaller.sha256Hex(ofFileAt: downloaded)
        guard sha == manifest.sha256.lowercased() else {
          throw UpdateInstallError.bad("sha256 mismatch — got \(sha)")
        }
        self?.log("update: verified sha256 \(sha) (\(size) bytes)")
        let staged = try UpdateInstaller.stage(dmg: downloaded, manifest: manifest, updateDir: updateDir)
        DispatchQueue.main.async {
          guard let self else { return }
          self.installInFlight = false
          self.setStatus(.installing)
          self.beginSwap(staged: staged, updateDir: updateDir)
        }
      } catch {
        DispatchQueue.main.async {
          guard let self else { return }
          self.installInFlight = false
          self.fail("\(error)")
        }
      }
    }
  }

  private func beginSwap(staged: URL, updateDir: URL) {
    let target = Bundle.main.bundleURL
    do {
      try UpdateInstaller.launchHelper(target: target, staged: staged, updateDir: updateDir, log: log)
    } catch {
      fail("\(error)")
      return
    }
    log("update: quitting to swap in \(staged.lastPathComponent) at \(target.path)")
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
      NSApp.terminate(nil)
    }
  }

  private func fail(_ message: String) {
    installInFlight = false
    lastError = message
    setStatus(.failed(message))
    log("update: FAILED — \(message)")
  }

  /// The wire `update` snapshot: what the agent's `app.update` tool reads.
  func snapshot() -> [String: Any] {
    var out: [String: Any] = [
      "ok": true,
      "current": ["version": currentVersion, "build": currentBuild] as [String: Any],
      "state": stateName,
    ]
    if let manifest = available {
      out["available"] = [
        "version": manifest.version,
        "build": manifest.build,
        "dmg": manifest.dmgURL(base: base)?.absoluteString ?? manifest.dmg,
        "sha256": manifest.sha256,
        "size": manifest.size ?? 0,
        "notes": manifest.notes ?? "",
      ] as [String: Any]
    }
    if case .downloading(let fraction) = status {
      out["progress"] = fraction
    }
    if let lastError { out["error"] = lastError }
    return out
  }
}

/// URLSession download delegate wrapper — one file, with a progress callback.
final class UpdateDownloader: NSObject, URLSessionDownloadDelegate {
  private let url: URL
  private let destination: URL
  private let onProgress: (Double) -> Void
  private let completion: (Result<URL, Error>) -> Void
  private var session: URLSession?
  private var finished = false

  init(
    url: URL, destination: URL, onProgress: @escaping (Double) -> Void,
    completion: @escaping (Result<URL, Error>) -> Void
  ) {
    self.url = url
    self.destination = destination
    self.onProgress = onProgress
    self.completion = completion
    super.init()
  }

  func start() {
    let config = URLSessionConfiguration.ephemeral
    config.timeoutIntervalForRequest = 60
    config.timeoutIntervalForResource = 1800
    let session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
    self.session = session
    var request = URLRequest(url: url)
    request.setValue("Skysuit/update", forHTTPHeaderField: "User-Agent")
    session.downloadTask(with: request).resume()
  }

  private func finish(_ result: Result<URL, Error>) {
    guard !finished else { return }
    finished = true
    session?.finishTasksAndInvalidate()
    completion(result)
  }

  func urlSession(
    _ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64
  ) {
    guard totalBytesExpectedToWrite > 0 else { return }
    onProgress(Double(totalBytesWritten) / Double(totalBytesExpectedToWrite))
  }

  func urlSession(
    _ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL
  ) {
    if let http = downloadTask.response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
      finish(.failure(UpdateInstallError.bad("the update server answered HTTP \(http.statusCode)")))
      return
    }
    do {
      if FileManager.default.fileExists(atPath: destination.path) {
        try FileManager.default.removeItem(at: destination)
      }
      try FileManager.default.moveItem(at: location, to: destination)
      finish(.success(destination))
    } catch {
      finish(.failure(error))
    }
  }

  func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
    if let error { finish(.failure(error)) }
  }
}
