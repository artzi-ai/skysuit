import Compression
import Foundation

/// The `.skysuit` package — the Swift twin of `skysuit/packages/skins/src/package.ts`
///: one zip that carries a skin and DECLARES what it holds in a root
/// `manifest.json`.
///
///   manifest.json  { kind:"skin", formatVersion:1, id, name, version, engineVersion,
///                    contents:["skin.json", "face.png", …], author?, description? }
///   skin.json      the existing SkinManifest (id/version rewritten to the package's)
///   <assets>       the face artwork skin.json references (png/jpg/webp only)
///
/// The Mac app's Export writes it; the server runs the same gate on upload (nothing in the
/// package is executed, only images are allowed beside the two JSON files, zip-slip names are
/// refused, every decompression is bounded).

enum SkinPackageError: Error, LocalizedError, Equatable {
  case invalid(String)

  var errorDescription: String? {
    switch self {
    case .invalid(let message): return message
    }
  }
}

struct SkysuitPackageManifest: Codable, Equatable {
  var kind: String
  var formatVersion: Int
  var id: String
  var name: String
  var version: String
  var engineVersion: String
  var contents: [String]
  var author: String?
  var description: String?
}

/// A read-back package: the validated manifest, the skin JSON as carried, the files.
struct SkysuitPackage {
  var manifest: SkysuitPackageManifest
  var skinJSON: Data
  var files: [String: Data]
}

enum SkinPackage {
  static let ext = ".skysuit"
  static let formatVersion = 1
  static let maxEntries = 32
  static let maxFileBytes = 4 * 1024 * 1024
  static let maxTotalBytes = 8 * 1024 * 1024

  // MARK: - rules (mirror of the TS package)

  static func isSkinId(_ s: String) -> Bool {
    s.range(of: "^[a-z0-9][a-z0-9-]{7,9}$", options: .regularExpression) != nil
  }

  static func isVersion(_ s: String) -> Bool {
    s.range(of: "^[0-9]+\\.[0-9]+\\.[0-9]+$", options: .regularExpression) != nil
  }

  /// The next patch version of a 3-part semver ("1.0.0" → "1.0.1").
  static func nextPatchVersion(_ version: String) throws -> String {
    guard isVersion(version) else {
      throw SkinPackageError.invalid("version must be X.Y.Z, got \(version.debugDescription)")
    }
    let parts = version.split(separator: ".").map { Int($0) ?? 0 }
    return "\(parts[0]).\(parts[1]).\((parts.count > 2 ? parts[2] : 0) + 1)"
  }

  /// A suggested 8–10 char skin id for a name ("Hal 9000 Reborn" → "hal-9000-r"), deterministic.
  static func suggestSkinId(_ name: String) -> String {
    let lowered = name.lowercased()
    var slug = ""
    var lastDash = true
    for ch in lowered {
      if (ch >= "a" && ch <= "z") || (ch >= "0" && ch <= "9") {
        slug.append(ch)
        lastDash = false
      } else if !lastDash {
        slug.append("-")
        lastDash = true
      }
    }
    while slug.hasSuffix("-") { slug.removeLast() }
    if slug.count >= 8 { return String(trimDash(String(slug.prefix(10)))) }
    if slug.count >= 4 { return String(trimDash(String("\(slug)-\(stableSuffix(name, 4))".prefix(10)))) }
    let baseSlug = trimDash(String((slug.isEmpty ? "s" : slug).prefix(5)))
    let base = trimDash(String("\(baseSlug)-skin".prefix(5)))
    return String(trimDash(String("\(base)-\(stableSuffix(name, 4))".prefix(10))))
  }

  private static func trimDash(_ s: String) -> String {
    var t = s
    while t.hasSuffix("-") { t.removeLast() }
    return t
  }

  private static func stableSuffix(_ name: String, _ len: Int) -> String {
    var h: UInt32 = 0
    for scalar in name.unicodeScalars {
      h = h &* 31 &+ UInt32(scalar.value)
    }
    var out = String(h, radix: 36)
    while out.count < len { out = "0" + out }
    return String(out.prefix(len))
  }

  /// Validate a package entry name: no absolute path, no `..`, no backslash, plain posix.
  @discardableResult
  static func validateEntryName(_ name: String) throws -> String {
    guard !name.isEmpty else { throw SkinPackageError.invalid("package: empty entry name") }
    if name.contains("\\") || name.contains("\0") {
      throw SkinPackageError.invalid("package: entry name contains a forbidden character: \(name.debugDescription)")
    }
    if name.hasPrefix("/") {
      throw SkinPackageError.invalid("package: absolute entry name refused: \(name)")
    }
    let parts = name.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
    if parts.contains(where: { $0.isEmpty || $0 == "." || $0 == ".." }) || normalizePosix(name) != name {
      throw SkinPackageError.invalid("package: unsafe entry name refused: \(name)")
    }
    if name.range(of: "^[A-Za-z0-9_][A-Za-z0-9._/-]*$", options: .regularExpression) == nil {
      throw SkinPackageError.invalid("package: entry name has forbidden characters: \(name.debugDescription)")
    }
    return name
  }

  private static func normalizePosix(_ name: String) -> String {
    var stack: [String] = []
    for part in name.split(separator: "/", omittingEmptySubsequences: true) {
      if part == "." { continue }
      if part == ".." {
        if !stack.isEmpty { stack.removeLast() }
        continue
      }
      stack.append(String(part))
    }
    return stack.joined(separator: "/")
  }

  /// The asset files a skin's `face` block references (face artwork only).
  static func skinAssets(face: [String: Any]?) -> [String] {
    guard let face else { return [] }
    var out = Set<String>()
    if let image = face["image"] as? String, (try? validateEntryName(image)) != nil {
      out.insert(image)
    }
    if let idle = face["idle"] as? String, (try? validateEntryName(idle)) != nil {
      out.insert(idle)
    }
    if let states = face["states"] as? [String: Any] {
      for (_, value) in states {
        if let name = value as? String, (try? validateEntryName(name)) != nil { out.insert(name) }
      }
    }
    return out.sorted()
  }

  /// The entry name for a package file on disk (`<id>-<version>.skysuit`).
  static func packageFileName(id: String, version: String) -> String {
    "\(id)-\(version)\(ext)"
  }

  /// Validate a package manifest (parsed JSON data, never code).
  static func validate(manifest raw: [String: Any], source: String = "manifest.json") throws -> SkysuitPackageManifest {
    guard (raw["kind"] as? String) == "skin" else {
      let got = raw["kind"].map { "\($0)" } ?? "null"
      throw SkinPackageError.invalid("\(source): kind must be \"skin\" (got \(got))")
    }
    guard let fv = raw["formatVersion"] as? Int, fv == formatVersion else {
      throw SkinPackageError.invalid("\(source): formatVersion must be \(formatVersion) (got \(raw["formatVersion"].map { "\($0)" } ?? "null"))")
    }
    guard let id = raw["id"] as? String, isSkinId(id) else {
      throw SkinPackageError.invalid("\(source): id must be 8-10 lowercase chars/digits/hyphens (got \(raw["id"].map { "\($0)" } ?? "null"))")
    }
    guard let name = raw["name"] as? String, !name.trimmingCharacters(in: .whitespaces).isEmpty else {
      throw SkinPackageError.invalid("\(source): missing name")
    }
    guard let version = raw["version"] as? String, isVersion(version) else {
      throw SkinPackageError.invalid("\(source): version must be X.Y.Z (got \(raw["version"].map { "\($0)" } ?? "null"))")
    }
    guard let engineVersion = raw["engineVersion"] as? String, isVersion(engineVersion) else {
      throw SkinPackageError.invalid("\(source): engineVersion must be X.Y.Z (got \(raw["engineVersion"].map { "\($0)" } ?? "null"))")
    }
    guard let rawContents = raw["contents"] as? [String] else {
      throw SkinPackageError.invalid("\(source): contents must be a list of file names")
    }
    let contents = try Set(rawContents.map { try validateEntryName($0) }).sorted()
    let author = (raw["author"] as? String)?.trimmingCharacters(in: .whitespaces)
    let description = (raw["description"] as? String)?.trimmingCharacters(in: .whitespaces)
    return SkysuitPackageManifest(
      kind: "skin",
      formatVersion: formatVersion,
      id: id,
      name: name.trimmingCharacters(in: .whitespaces),
      version: version,
      engineVersion: engineVersion,
      contents: contents,
      author: (author?.isEmpty ?? true) ? nil : author,
      description: (description?.isEmpty ?? true) ? nil : description)
  }

  // MARK: - pack

  struct PackOptions {
    var engineVersion: String
    var id: String? = nil
    var version: String? = nil
    var author: String? = nil
    var description: String? = nil
  }

  /// Pack a skin directory into a `.skysuit` zip: manifest.json + skin.json (id/version
  /// rewritten to the package's) + the face assets the skin references.
  static func pack(dir: URL, options: PackOptions) throws -> Data {
    let skinFile = dir.appendingPathComponent("skin.json")
    guard FileManager.default.fileExists(atPath: skinFile.path) else {
      throw SkinPackageError.invalid("\(dir.path): no skin.json")
    }
    let rawData = try Data(contentsOf: skinFile)
    guard let raw = try? JSONSerialization.jsonObject(with: rawData) as? [String: Any] else {
      throw SkinPackageError.invalid("\(skinFile.path): not a JSON object")
    }
    let decoded: SkinManifest
    do {
      decoded = try JSONDecoder().decode(SkinManifest.self, from: rawData)
      _ = try Skins.validate(decoded, source: skinFile.path)
    } catch let error as SkinError {
      throw SkinPackageError.invalid(error.errorDescription ?? "invalid skin.json")
    } catch {
      throw SkinPackageError.invalid("\(skinFile.path): \(error.localizedDescription)")
    }
    let id = options.id ?? decoded.id
    let version = options.version ?? decoded.version
    guard isSkinId(id) else {
      throw SkinPackageError.invalid("package: id must be 8-10 lowercase chars/digits/hyphens (got \(id.debugDescription))")
    }
    guard isVersion(version) else {
      throw SkinPackageError.invalid("package: version must be X.Y.Z (got \(version.debugDescription))")
    }
    guard isVersion(options.engineVersion) else {
      throw SkinPackageError.invalid("package: engineVersion must be X.Y.Z (got \(options.engineVersion.debugDescription))")
    }
    var skinOut = raw
    skinOut["id"] = id
    skinOut["version"] = version
    skinOut.removeValue(forKey: "author")
    let face = raw["face"] as? [String: Any]
    var assets: [String] = []
    if let face {
      guard let image = face["image"] as? String else {
        throw SkinPackageError.invalid("\(skinFile.path): face.image missing")
      }
      var names = Set<String>()
      names.insert(try validateEntryName(image))
      if let idle = face["idle"] as? String { names.insert(try validateEntryName(idle)) }
      if let states = face["states"] as? [String: Any] {
        for (_, value) in states {
          guard let name = value as? String else {
            throw SkinPackageError.invalid("\(skinFile.path): face.states values must be file names")
          }
          names.insert(try validateEntryName(name))
        }
      }
      assets = names.sorted()
    }
    let description = options.description ?? decoded.description
    var manifestRaw: [String: Any] = [
      "kind": "skin",
      "formatVersion": formatVersion,
      "id": id,
      "name": decoded.name,
      "version": version,
      "engineVersion": options.engineVersion,
      "contents": ["skin.json"] + assets,
    ]
    if let author = options.author?.trimmingCharacters(in: .whitespaces), !author.isEmpty {
      manifestRaw["author"] = author
    }
    if let description, !description.trimmingCharacters(in: .whitespaces).isEmpty {
      manifestRaw["description"] = description
    }
    let manifest = try validate(manifest: manifestRaw)

    var entries: [(name: String, data: Data)] = []
    entries.append(("manifest.json", try jsonData(manifestRaw)))
    entries.append(("skin.json", try jsonData(skinOut)))
    var total = entries[0].data.count + entries[1].data.count
    for asset in assets {
      let file = dir.appendingPathComponent(asset)
      guard FileManager.default.fileExists(atPath: file.path) else {
        throw SkinPackageError.invalid("\(dir.path): face asset missing: \(asset)")
      }
      let data = try Data(contentsOf: file)
      if data.count > maxFileBytes {
        throw SkinPackageError.invalid("\(asset): exceeds \(maxFileBytes) bytes")
      }
      try checkImageMagic(asset, data)
      total += data.count
      entries.append((asset, data))
    }
    if entries.count > maxEntries {
      throw SkinPackageError.invalid("package: too many entries (\(entries.count) > \(maxEntries))")
    }
    if total > maxTotalBytes {
      throw SkinPackageError.invalid("package: archive exceeds \(maxTotalBytes) bytes uncompressed")
    }
    _ = manifest
    return SkinPackageZip.write(entries)
  }

  private static func jsonData(_ obj: [String: Any]) throws -> Data {
    var data = try JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys])
    data.append(0x0A)
    return data
  }

  private static func imageKind(_ name: String) -> String? {
    let lower = name.lowercased()
    if lower.hasSuffix(".png") { return "png" }
    if lower.hasSuffix(".jpg") || lower.hasSuffix(".jpeg") { return "jpg" }
    if lower.hasSuffix(".webp") { return "webp" }
    return nil
  }

  private static func checkImageMagic(_ name: String, _ data: Data) throws {
    let bytes = [UInt8](data.prefix(12))
    let kind = imageKind(name)
    let png = bytes.count >= 8 && bytes[0] == 0x89 && bytes[1] == 0x50 && bytes[2] == 0x4e && bytes[3] == 0x47
    let jpg = bytes.count >= 3 && bytes[0] == 0xff && bytes[1] == 0xd8 && bytes[2] == 0xff
    let webp = bytes.count >= 12 && bytes[0] == 0x52 && bytes[1] == 0x49 && bytes[2] == 0x46 && bytes[3] == 0x46
      && bytes[8] == 0x57 && bytes[9] == 0x45 && bytes[10] == 0x42 && bytes[11] == 0x50
    let ok = kind == "png" ? png : kind == "jpg" ? jpg : kind == "webp" ? webp : false
    guard ok else {
      throw SkinPackageError.invalid("package: \(name) is not a valid \(kind ?? "image") file")
    }
  }

  // MARK: - read (the same gate the server runs)

  static func read(_ data: Data) throws -> SkysuitPackage {
    let files = try SkinPackageZip.read(data)
    guard let manifestData = files["manifest.json"] else {
      throw SkinPackageError.invalid("package: manifest.json missing at the root")
    }
    guard let manifestRaw = (try? JSONSerialization.jsonObject(with: manifestData)) as? [String: Any] else {
      throw SkinPackageError.invalid("package: manifest.json is not valid JSON")
    }
    let manifest = try validate(manifest: manifestRaw)
    guard let skinData = files["skin.json"] else {
      throw SkinPackageError.invalid("package: skin.json missing")
    }
    let skin: SkinManifest
    do {
      skin = try JSONDecoder().decode(SkinManifest.self, from: skinData)
    } catch {
      throw SkinPackageError.invalid("package skin.json: \(error.localizedDescription)")
    }
    guard skin.id == manifest.id else {
      throw SkinPackageError.invalid("package: skin.json id \(skin.id.debugDescription) does not match manifest id \(manifest.id.debugDescription)")
    }
    let declared = Set(manifest.contents)
    for name in files.keys where name != "manifest.json" {
      if !declared.contains(name) {
        throw SkinPackageError.invalid("package: undeclared file in archive: \(name)")
      }
    }
    for name in declared where name != "skin.json" {
      guard let bytes = files[name] else {
        throw SkinPackageError.invalid("package: declared file missing from archive: \(name)")
      }
      guard imageKind(name) != nil else {
        throw SkinPackageError.invalid("package: only image assets are allowed beside skin.json (got \(name))")
      }
      try checkImageMagic(name, bytes)
    }
    let rawSkin = (try? JSONSerialization.jsonObject(with: skinData)) as? [String: Any]
    for asset in skinAssets(face: rawSkin?["face"] as? [String: Any]) where !declared.contains(asset) {
      throw SkinPackageError.invalid("package: skin.face references \(asset), which is not in contents")
    }
    return SkysuitPackage(manifest: manifest, skinJSON: skinData, files: files)
  }
}

// MARK: - minimal zip (stored / deflate), bounded

enum SkinPackageZip {
  static func crc32(_ data: Data) -> UInt32 {
  var table = [UInt32](repeating: 0, count: 256)
  for n in 0..<256 {
    var c = UInt32(n)
    for _ in 0..<8 { c = (c & 1) != 0 ? (0xedb88320 ^ (c >> 1)) : (c >> 1) }
    table[n] = c
  }
  var c: UInt32 = 0xffffffff
  for b in data {
    c = table[Int((c ^ UInt32(b)) & 0xff)] ^ (c >> 8)
  }
  return c ^ 0xffffffff
}

  static func deflateRaw(_ data: Data) -> Data? {
  guard !data.isEmpty else { return Data() }
  let src = [UInt8](data)
  let capacity = data.count + data.count / 16 + 256
  var out = [UInt8](repeating: 0, count: capacity)
  let n = compression_encode_buffer(&out, capacity, src, src.count, nil, COMPRESSION_ZLIB)
  guard n > 0, n < data.count else { return nil }
  return Data(out[0..<n])
}

  static func inflateRaw(_ payload: Data, maxOutput: Int) throws -> Data {
  let src = [UInt8](payload)
  var out = [UInt8](repeating: 0, count: maxOutput)
  let n = compression_decode_buffer(&out, maxOutput, src, src.count, nil, COMPRESSION_ZLIB)
  guard n > 0 else { throw SkinPackageError.invalid("package: decompression failed") }
  return Data(out[0..<n])
}

  static func write(_ entries: [(name: String, data: Data)]) -> Data {
  var out = Data()
  var central = Data()
  var offset: UInt32 = 0
  let now = Date()
  let cal = Calendar.current
  let comps = cal.dateComponents([.year, .month, .day, .hour, .minute, .second], from: now)
  let dosTime = UInt16((((comps.hour ?? 0) & 0x1f) << 11) | (((comps.minute ?? 0) & 0x3f) << 5) | (((comps.second ?? 0) >> 1) & 0x1f))
  let dosDate = UInt16(((((comps.year ?? 1980) - 1980) & 0x7f) << 9) | (((comps.month ?? 1) & 0x0f) << 5) | ((comps.day ?? 1) & 0x1f))

  func u16(_ v: UInt16) -> Data { withUnsafeBytes(of: v.littleEndian) { Data($0) } }
  func u32(_ v: UInt32) -> Data { withUnsafeBytes(of: v.littleEndian) { Data($0) } }

  for entry in entries {
    let name = Data(entry.name.utf8)
    let data = entry.data
    let crc = crc32(data)
    let deflated = deflateRaw(data)
    let useDeflate = deflated != nil
    let payload = useDeflate ? deflated! : data
    let method: UInt16 = useDeflate ? 8 : 0

    var local = Data()
    local.append(u32(0x0403_4b50))
    local.append(u16(20))
    local.append(u16(0x0800))  // UTF-8 names
    local.append(u16(method))
    local.append(u16(dosTime))
    local.append(u16(dosDate))
    local.append(u32(crc))
    local.append(u32(UInt32(payload.count)))
    local.append(u32(UInt32(data.count)))
    local.append(u16(UInt16(name.count)))
    local.append(u16(0))
    out.append(local)
    out.append(name)
    out.append(payload)

    central.append(u32(0x0201_4b50))
    central.append(u16(20))
    central.append(u16(20))
    central.append(u16(0x0800))
    central.append(u16(method))
    central.append(u16(dosTime))
    central.append(u16(dosDate))
    central.append(u32(crc))
    central.append(u32(UInt32(payload.count)))
    central.append(u32(UInt32(data.count)))
    central.append(u16(UInt16(name.count)))
    central.append(u16(0))
    central.append(u16(0))
    central.append(u16(0))
    central.append(u16(0))
    central.append(u32(0))
    central.append(u32(offset))
    central.append(name)

    offset += UInt32(local.count + name.count + payload.count)
  }
  let centralOffset = offset
  out.append(central)
  var eocd = Data()
  eocd.append(u32(0x0605_4b50))
  eocd.append(u16(0))
  eocd.append(u16(0))
  eocd.append(u16(UInt16(entries.count)))
  eocd.append(u16(UInt16(entries.count)))
  eocd.append(u32(UInt32(central.count)))
  eocd.append(u32(centralOffset))
  eocd.append(u16(0))
  out.append(eocd)
  return out
}

  static func read(_ data: Data) throws -> [String: Data] {
  let b = [UInt8](data)
  func u16(_ at: Int) -> UInt16 { UInt16(b[at]) | (UInt16(b[at + 1]) << 8) }
  func u32(_ at: Int) -> UInt32 {
    UInt32(b[at]) | (UInt32(b[at + 1]) << 8) | (UInt32(b[at + 2]) << 16) | (UInt32(b[at + 3]) << 24)
  }
  var eocd = -1
  let minPos = max(0, b.count - 65557)
  var i = b.count - 22
  while i >= minPos {
    if u32(i) == 0x0605_4b50 { eocd = i; break }
    i -= 1
  }
  guard eocd >= 0 else {
    throw SkinPackageError.invalid("package: not a zip archive (no end-of-central-directory)")
  }
  let count = Int(u16(eocd + 10))
  let cdOffset = Int(u32(eocd + 16))
  guard count <= SkinPackage.maxEntries else {
    throw SkinPackageError.invalid("package: too many entries (\(count) > \(SkinPackage.maxEntries))")
  }
  var out: [String: Data] = [:]
  var total = 0
  var p = cdOffset
  for _ in 0..<count {
    guard p + 46 <= b.count, u32(p) == 0x0201_4b50 else {
      throw SkinPackageError.invalid("package: corrupt central directory")
    }
    let flags = u16(p + 8)
    let method = u16(p + 10)
    let crc = u32(p + 16)
    let compSize = Int(u32(p + 20))
    let uncompSize = Int(u32(p + 24))
    let nameLen = Int(u16(p + 28))
    let extraLen = Int(u16(p + 30))
    let commentLen = Int(u16(p + 32))
    let localOffset = Int(u32(p + 42))
    if compSize == 0xffff_ffff || uncompSize == 0xffff_ffff || localOffset == 0xffff_ffff {
      throw SkinPackageError.invalid("package: zip64 is not supported")
    }
    if flags & 0x0001 != 0 { throw SkinPackageError.invalid("package: encrypted entries are refused") }
    guard p + 46 + nameLen <= b.count else { throw SkinPackageError.invalid("package: corrupt central directory") }
    let rawName = String(decoding: b[(p + 46)..<(p + 46 + nameLen)], as: UTF8.self)
    let name = try SkinPackage.validateEntryName(rawName)
    if out[name] != nil { throw SkinPackageError.invalid("package: duplicate entry \(name)") }
    if uncompSize > SkinPackage.maxFileBytes {
      throw SkinPackageError.invalid("package: \(name) exceeds \(SkinPackage.maxFileBytes) bytes")
    }
    total += uncompSize
    if total > SkinPackage.maxTotalBytes {
      throw SkinPackageError.invalid("package: archive exceeds \(SkinPackage.maxTotalBytes) bytes uncompressed")
    }
    guard localOffset + 30 <= b.count, u32(localOffset) == 0x0403_4b50 else {
      throw SkinPackageError.invalid("package: corrupt local header for \(name)")
    }
    let lNameLen = Int(u16(localOffset + 26))
    let lExtraLen = Int(u16(localOffset + 28))
    let dataStart = localOffset + 30 + lNameLen + lExtraLen
    guard dataStart + compSize <= b.count else {
      throw SkinPackageError.invalid("package: truncated entry \(name)")
    }
    let payload = Data(b[dataStart..<(dataStart + compSize)])
    let bytes: Data
    if method == 0 {
      bytes = payload
    } else if method == 8 {
      bytes = try inflateRaw(payload, maxOutput: SkinPackage.maxFileBytes)
    } else {
      throw SkinPackageError.invalid("package: unsupported compression method \(method) on \(name)")
    }
    if bytes.count != uncompSize {
      throw SkinPackageError.invalid("package: size mismatch on \(name)")
    }
    if crc32(bytes) != crc {
      throw SkinPackageError.invalid("package: checksum mismatch on \(name)")
    }
    out[name] = bytes
    p += 46 + nameLen + extraLen + commentLen
  }
  return out
}
}
