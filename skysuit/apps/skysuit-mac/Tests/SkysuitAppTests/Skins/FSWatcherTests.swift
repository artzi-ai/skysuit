import XCTest
@testable import SkysuitApp

final class FSWatcherTests: XCTestCase {
  func testOnChangeIsDeliveredOnTheMainThread() {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(
      "skysuit-fswatcher-\(UUID().uuidString)", isDirectory: true)
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }

    let fired = expectation(description: "watcher fired")
    var onMain = false
    let watcher = FSWatcher(paths: [dir.path], debounce: 0.05, ignoreSelf: false) {
      onMain = Thread.isMainThread
      fired.fulfill()
    }
    Thread.sleep(forTimeInterval: 0.2)
    try? "hi\n".write(to: dir.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
    wait(for: [fired], timeout: 5)
    XCTAssertTrue(onMain, "FSWatcher must deliver onChange on the main thread")
    watcher.stop()
  }
}
