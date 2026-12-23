import CryptoKit
import Foundation

enum UpdateInstallError: Error, CustomStringConvertible {
  case bad(String)
  case tool(String)

  var description: String {
    switch self {
    case .bad(let why): return why
    case .tool(let why): return why
    }
  }
}

/// The local half of over-the-air update: digest, mount, verify, stage and the
/// detached swap helper. Everything here is callable without a network so the
/// pieces can be tested on a real (small) bundle.
enum UpdateInstaller {
  /// `~/Library/Application Support/Skysuit/Update` — downloads and the staged copy.
  static func updateDir(fileManager: FileManager = .default) -> URL {
    let support = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
      ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support", isDirectory: true)
    return support.appendingPathComponent("Skysuit", isDirectory: true)
      .appendingPathComponent("Update", isDirectory: true)
  }

  /// Lowercase hex sha256 of a file on disk, streamed in 1 MiB chunks.
  static func sha256Hex(ofFileAt url: URL) throws -> String {
    let handle = try FileHandle(forReadingFrom: url)
    defer { try? handle.close() }
    var hasher = SHA256()
    while true {
      let data = try handle.read(upToCount: 1 << 20) ?? Data()
      if data.isEmpty { break }
      hasher.update(data: data)
    }
    return hasher.finalize().map { String(format: "%02x", $0) }.joined()
  }

  struct ToolResult {
    let status: Int32
    let out: String
    let err: String
  }

  /// Run a tool, capturing stdout and stderr (blocks until it exits).
  static func run(_ path: String, _ args: [String]) -> ToolResult {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: path)
    process.arguments = args
    let outPipe = Pipe()
    let errPipe = Pipe()
    process.standardOutput = outPipe
    process.standardError = errPipe
    do {
      try process.run()
    } catch {
      return ToolResult(status: -1, out: "", err: "\(error)")
    }
    let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
    let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    return ToolResult(
      status: process.terminationStatus,
      out: String(data: outData, encoding: .utf8) ?? "",
      err: String(data: errData, encoding: .utf8) ?? "")
  }

  /// A distribution build's identity: bundle id `app.skysuit.mac`, the manifest's
  /// build number, and a valid (deep, strict) code signature naming the same id.
  static func verifyApp(at app: URL, expectedBuild: Int) throws {
    guard let bundle = Bundle(url: app) else {
      throw UpdateInstallError.bad("no app bundle at \(app.path)")
    }
    guard bundle.bundleIdentifier == "app.skysuit.mac" else {
      throw UpdateInstallError.bad(
        "the staged app is \(bundle.bundleIdentifier ?? "unidentified"), not app.skysuit.mac")
    }
    let build = (bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String) ?? ""
    guard Int(build) == expectedBuild else {
      throw UpdateInstallError.bad(
        "the staged app is build \(build.isEmpty ? "?" : build), the manifest says build \(expectedBuild)")
    }
    let verify = run("/usr/bin/codesign", ["--verify", "--deep", "--strict", app.path])
    guard verify.status == 0 else {
      let detail = (verify.err + verify.out).trimmingCharacters(in: .whitespacesAndNewlines)
      throw UpdateInstallError.bad("the staged app's signature does not verify — \(detail)")
    }
    let info = run("/usr/bin/codesign", ["-dv", "--verbose=2", app.path])
    let text = info.out + info.err
    guard text.contains("Identifier=app.skysuit.mac") else {
      throw UpdateInstallError.bad("the staged app's signature names another identifier")
    }
  }

  /// Mount the DMG read-only, find Skysuit.app, verify it, and copy it into
  /// `<updateDir>/staged/Skysuit.app`. The volume is always detached and the
  /// mountpoint removed. Returns the staged app URL.
  static func stage(dmg: URL, manifest: UpdateManifest, updateDir: URL) throws -> URL {
    let fm = FileManager.default
    try fm.createDirectory(at: updateDir, withIntermediateDirectories: true)
    let mount = updateDir.appendingPathComponent("mnt-\(UUID().uuidString.prefix(8))", isDirectory: true)
    try fm.createDirectory(at: mount, withIntermediateDirectories: true)
    defer {
      _ = run("/usr/bin/hdiutil", ["detach", mount.path, "-force"])
      try? fm.removeItem(at: mount)
    }
    let attach = run(
      "/usr/bin/hdiutil",
      ["attach", "-readonly", "-nobrowse", "-noautoopen", "-mountpoint", mount.path, dmg.path])
    guard attach.status == 0 else {
      let detail = (attach.err + attach.out).trimmingCharacters(in: .whitespacesAndNewlines)
      throw UpdateInstallError.tool("hdiutil attach failed — \(detail)")
    }
    let mountedApp = mount.appendingPathComponent("Skysuit.app")
    guard fm.fileExists(atPath: mountedApp.path) else {
      throw UpdateInstallError.bad("the DMG carries no Skysuit.app")
    }
    try verifyApp(at: mountedApp, expectedBuild: manifest.build)

    let stagedDir = updateDir.appendingPathComponent("staged", isDirectory: true)
    try? fm.removeItem(at: stagedDir)
    try fm.createDirectory(at: stagedDir, withIntermediateDirectories: true)
    let stagedApp = stagedDir.appendingPathComponent("Skysuit.app")
    let ditto = run("/usr/bin/ditto", [mountedApp.path, stagedApp.path])
    guard ditto.status == 0 else {
      let detail = (ditto.err + ditto.out).trimmingCharacters(in: .whitespacesAndNewlines)
      throw UpdateInstallError.tool("ditto failed — \(detail)")
    }
    // the copy is what gets swapped in — verify the bytes that will actually land
    try verifyApp(at: stagedApp, expectedBuild: manifest.build)
    return stagedApp
  }

  /// The detached helper script: waits for the old app to exit, keeps the old bundle
  /// as a backup, moves the staged bundle in, reopens it, and restores the backup
  /// when the new app does not stay up.
  /// argv: target-app staged-app backup-app old-pid log
  static let applyScript = """
  #!/bin/sh
  # Skysuit OTA swap helper — written by UpdateInstaller; runs detached after the app quits.
  # argv: target-app staged-app backup-app old-pid log
  trap '' HUP
  TARGET="$1"; STAGED="$2"; BACKUP="$3"; OLDPID="$4"; LOG="$5"
  say() { echo "$(date -u +%Y-%m-%dT%H:%M:%SZ) apply: $*" >> "$LOG" 2>/dev/null || true; }
  if [ -z "$TARGET" ] || [ -z "$STAGED" ] || [ ! -d "$STAGED" ]; then
    say "missing staged app — nothing touched"; exit 1
  fi
  i=0
  while [ -n "$OLDPID" ] && kill -0 "$OLDPID" 2>/dev/null && [ "$i" -lt 600 ]; do sleep 0.1; i=$((i+1)); done
  if [ -n "$OLDPID" ] && kill -0 "$OLDPID" 2>/dev/null; then
    say "old app (pid $OLDPID) still running — nothing touched"; exit 1
  fi
  pkill -f "$TARGET/Contents/MacOS/skysuit" 2>/dev/null || true
  sleep 0.3
  rm -rf "$BACKUP"
  if ! mv "$TARGET" "$BACKUP" 2>>"$LOG"; then
    say "could not move the old bundle aside — nothing touched"; exit 1
  fi
  if ! mv "$STAGED" "$TARGET" 2>>"$LOG"; then
    say "could not move the new bundle in — restoring the old one"
    rm -rf "$TARGET"; mv "$BACKUP" "$TARGET" 2>>"$LOG"; open "$TARGET" >>"$LOG" 2>&1
    exit 1
  fi
  xattr -dr com.apple.quarantine "$TARGET" 2>/dev/null || true
  if ! open "$TARGET" >>"$LOG" 2>&1; then
    say "new bundle installed but open failed — restoring the old one"
    rm -rf "$TARGET"; mv "$BACKUP" "$TARGET" 2>>"$LOG"; open "$TARGET" >>"$LOG" 2>&1
    exit 1
  fi
  sleep 3
  if pgrep -f "$TARGET/Contents/MacOS/skysuit" >/dev/null 2>&1; then
    say "swapped in $TARGET and reopened it — removing the backup"
    rm -rf "$BACKUP"
    exit 0
  fi
  say "the new bundle did not stay up — restoring the old one"
  pkill -f "$TARGET/Contents/MacOS/skysuit" 2>/dev/null || true
  rm -rf "$TARGET"; mv "$BACKUP" "$TARGET" 2>>"$LOG"; open "$TARGET" >>"$LOG" 2>&1
  exit 1
  """

  static func backupURL(for target: URL, updateDir: URL) -> URL {
    updateDir.appendingPathComponent("backup-\(target.lastPathComponent)", isDirectory: true)
  }

  /// Write the helper beside the staged copy and launch it detached. The app must
  /// quit right after this returns (the helper waits for its pid to disappear).
  static func launchHelper(
    target: URL, staged: URL, updateDir: URL, pid: Int32 = ProcessInfo.processInfo.processIdentifier,
    log: (String) -> Void
  ) throws {
    let fm = FileManager.default
    try fm.createDirectory(at: updateDir, withIntermediateDirectories: true)
    let script = updateDir.appendingPathComponent("apply.sh")
    try applyScript.write(to: script, atomically: true, encoding: .utf8)
    try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
    let logFile = updateDir.appendingPathComponent("update.log")
    if !fm.fileExists(atPath: logFile.path) { fm.createFile(atPath: logFile.path, contents: nil) }
    let backup = backupURL(for: target, updateDir: updateDir)
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/bin/sh")
    process.arguments = [script.path, target.path, staged.path, backup.path, String(pid), logFile.path]
    process.standardInput = FileHandle.nullDevice
    process.standardOutput = FileHandle.nullDevice
    process.standardError = FileHandle.nullDevice
    do {
      try process.run()
    } catch {
      throw UpdateInstallError.bad("could not launch the swap helper — \(error)")
    }
    log("update: swap helper started (pid \(process.processIdentifier)) — waiting for this app to quit")
  }
}
