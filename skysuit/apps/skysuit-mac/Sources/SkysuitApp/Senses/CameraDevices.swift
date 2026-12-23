import AVFoundation
import Foundation

/// One camera the Mac can see (built-in · iPhone Continuity · USB) — the same shape
/// `skysuit-camera devices` and the host relay's `/cameras.json` emit
///.
struct CameraDeviceInfo: Codable, Equatable {
  let name: String
  let uniqueId: String?
  let model: String?
  let connected: Bool?

  init(name: String, uniqueId: String? = nil, model: String? = nil, connected: Bool? = nil) {
    self.name = name
    self.uniqueId = uniqueId
    self.model = model
    self.connected = connected
  }

  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    name = try c.decode(String.self, forKey: .name)
    uniqueId = try? c.decode(String.self, forKey: .uniqueId)
    model = try? c.decode(String.self, forKey: .model)
    connected = try? c.decode(Bool.self, forKey: .connected)
  }
}

/// The camera list a `/cameras.json` answer carries — `{ devices, selected }`.
struct CameraDeviceList: Codable, Equatable {
  let devices: [CameraDeviceInfo]
  let selected: String?

  init(devices: [CameraDeviceInfo], selected: String? = nil) {
    self.devices = devices
    self.selected = selected
  }

  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    devices = (try? c.decode([CameraDeviceInfo].self, forKey: .devices)) ?? []
    selected = try? c.decode(String.self, forKey: .selected)
  }
}

/// The relay camera source a guest app reads — `<data>/camera/relay.json` `{ url, intervalMs }`
///. Present ⇒ the guest's camera comes over HTTP from the host relay and the
/// Camera submenu lists / switches the HOST's cameras through it.
struct RelayCameraSource: Codable, Equatable {
  let url: String

  static let fileName = "relay.json"
  static func path(cameraDir: URL) -> URL { cameraDir.appendingPathComponent(fileName) }

  static func read(cameraDir: URL) -> RelayCameraSource? {
    guard let data = try? Data(contentsOf: path(cameraDir: cameraDir)),
      let cfg = try? JSONDecoder().decode(RelayCameraSource.self, from: data)
    else { return nil }
    let trimmed = cfg.url.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return nil }
    return RelayCameraSource(
      url: trimmed.hasSuffix("/") ? String(trimmed.dropLast()) : trimmed)
  }
}

/// The Camera submenu's model — pure and testable: the rows ("Auto (built-in)", then every
/// device) and which one is CHECKED; a pick writes `<data>/camera/device.json` (the host app's
/// watch helper restarts its `--camera` on it — `CameraWatchController.ensure`), or the guest
/// POSTs `/select` on the relay.
enum CameraPicker {
  static let autoTitle = "Auto (built-in)"
  static let autoName = "auto"

  /// One row of the menu: the title shown, the camera name it selects, and whether it is the
  /// current pick.
  struct Row: Equatable {
    let title: String
    let camera: String
    let checked: Bool
  }

  /// The row list for a device list + the selected pref. An absent pref ("") or "auto" is
  /// Auto; a device is checked when the pref matches its name or its uniqueId (case-insensitive).
  static func rows(devices: [CameraDeviceInfo], selected: String?) -> [Row] {
    let sel = (selected ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    let auto = sel.isEmpty || sel == autoName
    var out: [Row] = [Row(title: autoTitle, camera: autoName, checked: auto)]
    for d in devices {
      let id = (d.uniqueId ?? "").lowercased()
      let checked = !auto && (sel == d.name.lowercased() || (id != "" && sel == id))
      out.append(Row(title: d.name, camera: d.name, checked: checked))
    }
    return out
  }

  /// Write the device pref the watch helper reads — `<data>/camera/device.json` `{ camera, at }`.
  @discardableResult
  static func writePref(cameraDir: URL, camera: String, now: Date = Date()) -> CameraDevicePref {
    let pref = CameraDevicePref(camera: camera, at: ISO8601DateFormatter().string(from: now))
    try? FileManager.default.createDirectory(at: cameraDir, withIntermediateDirectories: true)
    let enc = JSONEncoder()
    enc.outputFormatting = [.sortedKeys]
    if let data = try? enc.encode(pref) {
      try? data.write(to: CameraDevicePref.path(cameraDir: cameraDir), options: .atomic)
    }
    return pref
  }

  /// This Mac's cameras — the app is the Camera TCC-granted process; listing needs no prompt.
  static func localDevices() -> [CameraDeviceInfo] {
    var types: [AVCaptureDevice.DeviceType] = [.builtInWideAngleCamera]
    if #available(macOS 14.0, *) {
      types += [.external, .continuityCamera]
    }
    let session = AVCaptureDevice.DiscoverySession(
      deviceTypes: types, mediaType: .video, position: .unspecified)
    return session.devices.map {
      CameraDeviceInfo(
        name: $0.localizedName, uniqueId: $0.uniqueID, model: $0.modelID, connected: $0.isConnected)
    }
  }
}

/// The relay's two Camera-submenu calls: GET `/cameras.json` and POST `/select {"camera"}`.
enum RelayCameraClient {
  static func fetchDevices(
    url: String, completion: @escaping (CameraDeviceList?) -> Void
  ) {
    guard let u = URL(string: "\(url)/cameras.json") else {
      completion(nil)
      return
    }
    var req = URLRequest(url: u)
    req.timeoutInterval = 12
    req.cachePolicy = .reloadIgnoringLocalCacheData
    URLSession.shared.dataTask(with: req) { data, _, _ in
      let list = data.flatMap { try? JSONDecoder().decode(CameraDeviceList.self, from: $0) }
      DispatchQueue.main.async { completion(list) }
    }.resume()
  }

  static func select(url: String, camera: String, completion: @escaping (Bool) -> Void) {
    guard let u = URL(string: "\(url)/select") else {
      completion(false)
      return
    }
    var req = URLRequest(url: u)
    req.httpMethod = "POST"
    req.timeoutInterval = 12
    req.setValue("application/json", forHTTPHeaderField: "content-type")
    req.httpBody = try? JSONSerialization.data(withJSONObject: ["camera": camera])
    URLSession.shared.dataTask(with: req) { _, resp, _ in
      let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
      DispatchQueue.main.async { completion((200..<300).contains(code)) }
    }.resume()
  }
}

/// MULTI-CAM AT ONCE: the host app watches the PRIMARY camera on
/// `camera/latest.png` (the HUD frame + the lens/presence driver) and EVERY OTHER connected
/// camera with its own helper writing `camera/cams/<slug>/latest.png` + `presence.json`.
/// The plan is pure so the tests can name the slug, the primary pick (the same built-in-first
/// rule the helper's `pickDevice` uses), and the extras without a camera connected.
struct CameraWatchExtra: Equatable {
  let slug: String
  let device: CameraDeviceInfo
}

enum CameraWatchPlan {
  /// A camera name as a directory-safe slug: `elismini Camera` → `elismini-camera`.
  static func slug(_ name: String) -> String {
    var out = ""
    for ch in name.lowercased().unicodeScalars {
      if (ch >= "a" && ch <= "z") || (ch >= "0" && ch <= "9") {
        out.unicodeScalars.append(ch)
      } else if !out.isEmpty && !out.hasSuffix("-") {
        out.append("-")
      }
    }
    while out.hasSuffix("-") { out.removeLast() }
    return out
  }

  /// The camera the primary watch helper captures — mirrors `pickDevice` in
  /// `skysuit-camera.swift`: a hint matches name/model substring or exact uniqueId,
  /// else the built-in is preferred, else the first connected device.
  static func primary(devices: [CameraDeviceInfo], pref: String) -> CameraDeviceInfo? {
    let all = devices.filter { $0.connected ?? true }
    let h = pref.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    if !h.isEmpty && h != CameraPicker.autoName {
      if let d = all.first(where: {
        $0.name.lowercased().contains(h) || ($0.model ?? "").lowercased().contains(h)
          || ($0.uniqueId ?? "").lowercased() == h
      }) { return d }
    }
    if let builtIn = all.first(where: {
      let n = $0.name.lowercased()
      return n.contains("macbook") || n.contains("facetime") || n.contains("built-in")
    }) { return builtIn }
    return all.first
  }

  /// Every connected camera other than the primary — one watcher each, unique slugs.
  static func extras(devices: [CameraDeviceInfo], pref: String) -> [CameraWatchExtra] {
    let p = primary(devices: devices, pref: pref)
    var used = Set<String>()
    if let p = p {
      let s = slug(p.name)
      used.insert(s.isEmpty ? "primary" : s)
    }
    var out: [CameraWatchExtra] = []
    for d in devices.filter({ $0.connected ?? true }) where d != p {
      let s = slug(d.name)
      var unique = s.isEmpty ? "camera" : s
      var n = 2
      while used.contains(unique) {
        unique = "\(s.isEmpty ? "camera" : s)-\(n)"
        n += 1
      }
      used.insert(unique)
      out.append(CameraWatchExtra(slug: unique, device: d))
    }
    return out
  }

  /// The index the host relay reads to name each camera's frame dir —
  /// `<data>/camera/cams/index.json`.
  struct IndexEntry: Codable, Equatable {
    let slug: String
    let name: String
    let uniqueId: String?
    let primary: Bool
  }

  struct IndexFile: Codable, Equatable {
    let at: String
    let primary: String?
    let cameras: [IndexEntry]
  }

  static func indexPath(cameraDir: URL) -> URL {
    cameraDir.appendingPathComponent("cams/index.json")
  }

  static func readIndex(cameraDir: URL) -> IndexFile? {
    guard let data = try? Data(contentsOf: indexPath(cameraDir: cameraDir)) else { return nil }
    return try? JSONDecoder().decode(IndexFile.self, from: data)
  }

  /// Write the index (atomic): the primary slug + one entry per watched camera.
  @discardableResult
  static func writeIndex(
    cameraDir: URL, primary: CameraDeviceInfo?, extras: [CameraWatchExtra], now: Date = Date()
  ) -> IndexFile {
    var entries: [IndexEntry] = []
    var primarySlug: String? = nil
    if let p = primary {
      let s = slug(p.name)
      let slug = s.isEmpty ? "primary" : s
      primarySlug = slug
      entries.append(IndexEntry(slug: slug, name: p.name, uniqueId: p.uniqueId, primary: true))
    }
    for x in extras {
      entries.append(IndexEntry(slug: x.slug, name: x.device.name, uniqueId: x.device.uniqueId, primary: false))
    }
    let file = IndexFile(at: ISO8601DateFormatter().string(from: now), primary: primarySlug, cameras: entries)
    try? FileManager.default.createDirectory(
      at: cameraDir.appendingPathComponent("cams", isDirectory: true), withIntermediateDirectories: true)
    let enc = JSONEncoder()
    enc.outputFormatting = [.sortedKeys]
    if let data = try? enc.encode(file) {
      try? data.write(to: indexPath(cameraDir: cameraDir), options: .atomic)
    }
    return file
  }
}
