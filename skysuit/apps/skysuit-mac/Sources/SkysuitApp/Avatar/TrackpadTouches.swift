import AppKit
import Foundation
import Darwin

/// how many fingers are on the trackpad when a click lands.
///
/// AppKit's indirect touch events (`event.touches(matching:in:)` and `touchesBegan`) never
/// reached the avatar's non-activating panel (measured 2026-12-24 on my-mac: every click
/// logged `· fallback`), so the count comes from the trackpad's own contact frames through
/// the system MultitouchSupport framework — the same source the three-finger-click utilities
/// read. It is loaded with `dlopen`/`dlsym`, so there is no link-time dependency, and a Mac
/// that lacks the framework simply reports 0 and the 1/2 fallback answers.
final class TrackpadTouches {
  static let shared = TrackpadTouches()

  /// A contact frame older than this is stale — a click on a mouse must not inherit the
  /// finger count of a touch that ended a second ago.
  static let maxAge: TimeInterval = 0.7

  private let lock = NSLock()
  private var counts: [OpaquePointer: (count: Int, at: Date)] = [:]
  private var lastNonZero: (count: Int, at: Date)?
  private var started = false
  /// How many trackpad devices the framework listed (0 = dlopen/dlsym/list failed).
  private var devices = 0
  /// Contact frames received since start() — 0 means the callback never fires.
  private var frames = 0
  /// How many times the device list was re-registered after a silent click or a wake.
  private var rescans = 0
  /// The resolved MultitouchSupport functions (nil until start() loads them).
  private var symbols: (createList: CreateListFunction, register: RegisterFunction, startDevice: StartFunction)?
  /// Throttles rescan() — a fallback click repeats it at most twice a second.
  private var lastRescanAt = Date.distantPast

  /// Fingers on the trackpad right now (summed over the touch devices that reported a
  /// recent frame; an idle device reporting 0 adds nothing). A finger lift makes the
  /// device report a 0-finger frame BEFORE the click's mouse-up arrives,
  /// so when the current total is 0 the last non-zero count within `maxAge` answers.
  var recentFingers: Int {
    lock.lock()
    defer { lock.unlock() }
    let now = Date()
    var total = 0
    for entry in counts.values where now.timeIntervalSince(entry.at) < Self.maxAge {
      total += entry.count
    }
    if total > 0 { return total }
    if let last = lastNonZero, now.timeIntervalSince(last.at) < Self.maxAge { return last.count }
    return 0
  }

  /// One diagnostic string for the click probe line: whether the framework loaded,
  /// whether any contact frame ever arrived, and how many rescans ran.
  var diagnostics: String {
    lock.lock()
    defer { lock.unlock() }
    return "devices=\(devices) frames=\(frames) rescans=\(rescans)"
  }

  /// THE FEED CAN GO SILENT WHILE ITS DEVICE POINTERS STILL LOOK ALIVE: the app's counter froze at 15252 and every click for half an hour logged
  /// `· fallback (devices=2 frames=15252)` — while a fresh process registered the same two
  /// trackpads and got 250 frames in 12 s. Re-list and re-register the devices: cheap, and
  /// throttled so a fallback click (a mouse click, a VM with no trackpad) cannot spin.
  func rescan() {
    lock.lock()
    let now = Date()
    if now.timeIntervalSince(lastRescanAt) < 2 {
      lock.unlock()
      return
    }
    lastRescanAt = now
    rescans += 1
    let s = symbols
    lock.unlock()
    guard let s else { return }
    guard let list = s.createList()?.takeRetainedValue() else { return }
    let count = CFArrayGetCount(list)
    for index in 0..<count {
      guard let raw = CFArrayGetValueAtIndex(list, index) else { continue }
      let device = OpaquePointer(raw)
      _ = s.register(device, Self.frameCallback)
      s.startDevice(device, 0)
    }
    lock.lock()
    devices = count
    lock.unlock()
  }

  private typealias FrameCallback = @convention(c) (
    OpaquePointer?, UnsafeRawPointer?, Int32, Double, Int32
  ) -> Void
  private typealias CreateListFunction = @convention(c) () -> Unmanaged<CFArray>?
  private typealias RegisterFunction = @convention(c) (OpaquePointer, FrameCallback?) -> Bool
  private typealias StartFunction = @convention(c) (OpaquePointer, Int32) -> Void

  private static let frameCallback: FrameCallback = { device, _, fingers, _, _ in
    guard let device else { return }
    TrackpadTouches.shared.update(device: device, fingers: Int(fingers))
  }

  private func update(device: OpaquePointer, fingers: Int) {
    lock.lock()
    let at = Date()
    counts[device] = (fingers, at)
    frames += 1
    if fingers > 0 { lastNonZero = (fingers, at) }
    lock.unlock()
  }

  /// Start listening to every trackpad on the machine. Safe to call twice.
  func start() {
    lock.lock()
    if started {
      lock.unlock()
      return
    }
    started = true
    lock.unlock()
    guard
      let handle = dlopen(
        "/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport", RTLD_LAZY)
    else { return }
    guard let listSymbol = dlsym(handle, "MTDeviceCreateList"),
      let registerSymbol = dlsym(handle, "MTRegisterContactFrameCallback"),
      let startSymbol = dlsym(handle, "MTDeviceStart")
    else { return }
    let createList = unsafeBitCast(listSymbol, to: CreateListFunction.self)
    let register = unsafeBitCast(registerSymbol, to: RegisterFunction.self)
    let startDevice = unsafeBitCast(startSymbol, to: StartFunction.self)
    lock.lock()
    symbols = (createList, register, startDevice)
    lock.unlock()
    rescan()
    // Sleep/wake is the classic moment a contact feed goes silent: re-register on wake.
    NSWorkspace.shared.notificationCenter.addObserver(
      forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
    ) { [weak self] _ in self?.rescan() }
  }
}
