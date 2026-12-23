// skysuit-camera — the macOS half of the `camera-mac` plugin:
// THE SUIT SEES THE ROOM — the webcam gives the suit a visual picture of the
// room, and the apparent size of the object in front of the camera drives the
// lens focus.
//
// One small CLI, five subcommands, JSON on stdout:
//
//   devices                          the video cameras (name · uniqueId · model)
//   permissions                      { camera: authorized | notDetermined | denied | restricted }
//   frame --out <png>                one webcam frame → PNG (--max-width N downsizes)
//   presence                         one frame, read for the OBJECT in front of it:
//                                    face → human body → attention saliency, its
//                                    size, and the lens FOCUS it implies (0 far … 1 near)
//   watch --lens <lens.json>         keep capturing: write the lens focus feed the
//          [--frame <latest.png>]    Skysuit app reads (`{at, focus}`) and the newest
//          [--presence <json>]       frame + presence reading; the HAL lens's focus
//          [--interval-ms 900]       ring then travels with how close the object is.
//
// Every refusal is a NAMED JSON error + exit 2 — never an empty success. The one
// TCC permission (Camera) is checked before the call and reported with its remedy.
//
// The DISTANCE PROXY: no MacBook camera has a depth sensor, so distance is read
// from the apparent SIZE of the object in the frame — a face first, then a human
// body, else the attention-saliency box. size = sqrt(bbox width × bbox height)
// as a fraction of the frame; focus = clamp((size − far) / (near − far), 0…1)
// with the per-kind (far, near) below. Nothing detectable ⇒ focus 0 (far).
//
// Build: swiftc -O -parse-as-library skysuit-camera.swift -o bin/skysuit-camera

import AVFoundation
import AppKit
import CoreImage
import CoreML
import CoreMedia
import Foundation
import ImageIO
import Vision

struct CameraError: Error {
  let code: String  // permission | no-camera | failed | usage
  let message: String
  var remedy: String? = nil
}

func fail(_ e: CameraError) -> Never {
  var obj: [String: Any] = ["error": e.code, "message": e.message]
  if let remedy = e.remedy { obj["remedy"] = remedy }
  if let data = try? JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys]),
    let s = String(data: data, encoding: .utf8)
  {
    print(s)
  } else {
    print("{\"error\":\"failed\",\"message\":\"unserialisable error\"}")
  }
  exit(2)
}

func emit(_ obj: Any) -> Never {
  if let data = try? JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys]),
    let s = String(data: data, encoding: .utf8)
  {
    print(s)
  } else {
    print("{\"error\":\"failed\",\"message\":\"unserialisable result\"}")
    exit(2)
  }
  exit(0)
}

let CAMERA_REMEDY =
  "System Settings → Privacy & Security → Camera → enable the app that runs Skysuit (node / the app), then quit and relaunch it"

func iso(_ d: Date = Date()) -> String {
  let f = ISO8601DateFormatter()
  f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
  return f.string(from: d)
}

func opt(_ name: String, _ args: [String]) -> String? {
  guard let i = args.firstIndex(of: "--\(name)"), i + 1 < args.count else { return nil }
  return args[i + 1]
}

func hasFlag(_ name: String, _ args: [String]) -> Bool { args.contains("--\(name)") }

func authLabel(_ st: AVAuthorizationStatus) -> String {
  switch st {
  case .authorized: return "authorized"
  case .notDetermined: return "notDetermined"
  case .denied: return "denied"
  case .restricted: return "restricted"
  @unknown default: return "unknown"
  }
}

func videoDevices() -> [AVCaptureDevice] {
  let types: [AVCaptureDevice.DeviceType] = [.builtInWideAngleCamera, .external, .continuityCamera]
  let s = AVCaptureDevice.DiscoverySession(
    deviceTypes: types, mediaType: .video, position: .unspecified)
  return s.devices
}

func pickDevice(_ hint: String?) -> AVCaptureDevice? {
  let all = videoDevices()
  if let h = hint?.lowercased(), !h.isEmpty {
    if let d = all.first(where: {
      $0.localizedName.lowercased().contains(h) || $0.modelID.lowercased().contains(h)
        || $0.uniqueID.lowercased() == h
    }) { return d }
  }
  // the built-in camera first; a Continuity Camera (an iPhone) is second choice
  if let builtIn = all.first(where: {
    let n = $0.localizedName.lowercased()
    return n.contains("macbook") || n.contains("facetime") || n.contains("built-in")
  }) { return builtIn }
  return all.first
}

/// Ask for the Camera permission when it has never been decided (one TCC prompt),
/// and refuse by name + remedy when it is denied.
func authorize() {
  let st = AVCaptureDevice.authorizationStatus(for: .video)
  if st == .authorized { return }
  if st == .notDetermined {
    let sem = DispatchSemaphore(value: 0)
    final class Box: @unchecked Sendable { var ok = false }
    let box = Box()
    AVCaptureDevice.requestAccess(for: .video) { ok in
      box.ok = ok
      sem.signal()
    }
    _ = sem.wait(timeout: .now() + 30)
    if box.ok { return }
  }
  fail(
    CameraError(
      code: "permission",
      message: "camera is \(authLabel(AVCaptureDevice.authorizationStatus(for: .video))) — the suit cannot see the room",
      remedy: CAMERA_REMEDY))
}

func fourCC(_ b: OSType) -> String {
  let bytes = [UInt8((b >> 24) & 0xff), UInt8((b >> 16) & 0xff), UInt8((b >> 8) & 0xff), UInt8(b & 0xff)]
  return String(bytes: bytes, encoding: .ascii) ?? "\(b)"
}

// ── THE DISTANCE PROXY ──────────────────────────────────────────────────────
// size = sqrt(width × height) of the object's bounding box as a fraction of the
// frame. (far, near): the size at which focus reads 0 and 1.
struct Band {
  let far: Double
  let near: Double
}

enum CameraFocus {
  static let faceBand = Band(far: 0.10, near: 0.40)
  static let humanBand = Band(far: 0.15, near: 0.60)
  static let salientBand = Band(far: 0.15, near: 0.65)

  /// focus 0 (far) … 1 (near) from an object's normalised bbox size.
  static func focus(kind: String, size: Double) -> Double {
    let b: Band
    switch kind {
    case "face": b = faceBand
    case "human": b = humanBand
    default: b = salientBand
    }
    let t = (size - b.far) / (b.near - b.far)
    return max(0, min(1, t))
  }

  /// the EMA of consecutive readings — stops a jittering box from shaking the lens.
  /// Time-based (alpha from the elapsed `dt`, not a fixed per-sample number):
  /// the approach is the same at any `--interval-ms`, and the time constant is
  /// short (an unhurried ease: 900 ms + alpha 0.35
  /// settled in ~2 s; 300 ms + tau 0.22 settles in ~0.5 s, and the app eases
  /// the remaining step on its 24 Hz tick — LensEase).
  static func smooth(_ previous: Double, _ next: Double, dt: TimeInterval = 0.9, tau: TimeInterval = 0.22) -> Double {
    guard dt > 0 else { return previous }
    let k = 1 - exp(-dt / tau)
    return max(0, min(1, previous + (next - previous) * k))
  }
}

/// The normalised size of a Vision bounding box: sqrt(w × h), clamped to the frame.
func boxSize(_ bb: CGRect) -> Double {
  let w = max(0, min(1, Double(bb.width)))
  let h = max(0, min(1, Double(bb.height)))
  return (w * h).squareRoot()
}

struct Presence {
  let kind: String?  // face | human | salient | nil
  let size: Double
  let focus: Double
  let faces: Int
  let bbox: CGRect?

  var json: [String: Any] {
    var o: [String: Any] = [
      "at": iso(),
      "object": kind ?? NSNull(),
      "size": (size * 1000).rounded() / 1000,
      "focus": (focus * 1000).rounded() / 1000,
      "faces": faces,
    ]
    if let bb = bbox {
      o["bbox"] = [
        "x": (Double(bb.origin.x) * 1000).rounded() / 1000,
        "y": (Double(bb.origin.y) * 1000).rounded() / 1000,
        "w": (Double(bb.width) * 1000).rounded() / 1000,
        "h": (Double(bb.height) * 1000).rounded() / 1000,
      ]
    }
    return o
  }
}

/// Read the frame for the object in front of the camera: a face first, then a
/// human body, else the attention-saliency box; no detection ⇒ focus 0 (far).
func analyze(_ buffer: CVPixelBuffer) -> Presence {
  let handler = VNImageRequestHandler(cvPixelBuffer: buffer, orientation: .up, options: [:])

  let faceReq = VNDetectFaceRectanglesRequest()
  try? handler.perform([faceReq])
  let faces = (faceReq.results ?? []) as [VNFaceObservation]
  if let biggest = faces.max(by: { boxSize($0.boundingBox) < boxSize($1.boundingBox) }) {
    let s = boxSize(biggest.boundingBox)
    return Presence(
      kind: "face", size: s, focus: CameraFocus.focus(kind: "face", size: s), faces: faces.count,
      bbox: biggest.boundingBox)
  }

  let humanReq = VNDetectHumanRectanglesRequest()
  humanReq.upperBodyOnly = false
  try? handler.perform([humanReq])
  let humans = (humanReq.results ?? []) as [VNHumanObservation]
  if let biggest = humans.max(by: { boxSize($0.boundingBox) < boxSize($1.boundingBox) }) {
    let s = boxSize(biggest.boundingBox)
    return Presence(
      kind: "human", size: s, focus: CameraFocus.focus(kind: "human", size: s), faces: 0,
      bbox: biggest.boundingBox)
  }

  let salReq = VNGenerateAttentionBasedSaliencyImageRequest()
  try? handler.perform([salReq])
  let sal = (salReq.results ?? []) as [VNSaliencyImageObservation]
  let objects = sal.first?.salientObjects ?? []
  if let biggest = objects.max(by: { boxSize($0.boundingBox) < boxSize($1.boundingBox) }) {
    let s = boxSize(biggest.boundingBox)
    return Presence(
      kind: "salient", size: s, focus: CameraFocus.focus(kind: "salient", size: s), faces: 0,
      bbox: biggest.boundingBox)
  }

  return Presence(kind: nil, size: 0, focus: 0, faces: 0, bbox: nil)
}

// ── FACE IDENTITY ───────────────────────────────────────────────────────────
// Face identity: when another person appears on the camera, identify the face;
// if the face is unknown, ask for the name and associate it with the name — so
// next time they go out of frame and come back you can greet them by it.
//
// Detection: `VNDetectFaceLandmarksRequest` gives every face in the frame plus
// its eye points. Identity: an eye-aligned face patch (eye midpoint centred,
// eye line horizontal, eye separation normalised to the patch) is printed with
// Vision's image feature print (`VNGenerateImageFeaturePrintRequest` revision
// 2 — 768 float32 values; its distance is the Euclidean L2 of the vectors).
// A face matches a name when min L2 distance to one of that name's prints is
// ≤ threshold (default 0.60; measured: same face 0.12–0.32, a
// different face 0.83–1.05).
//
// The gallery is `<camera>/faces.json`:   { threshold, faces: [{ name, at, prints: [[…]] }] }
// While a face is UNMATCHED the helper keeps its prints in
// `<camera>/unknown-face.json`   { at, bbox, prints: [[…]] }
// — the thing the name is given to on enroll. The watch re-reads the gallery
// when its mtime changes, so a new name is picked up without a restart.

let FACE_PATCH: CGFloat = 160  // the aligned patch, pixels
let FACE_EYE_SEP: CGFloat = 0.30  // eye separation as a fraction of the patch
let FACE_EYE_Y: CGFloat = 0.58  // eye midpoint height in the patch (CI: from bottom)
let FACE_UNKNOWN_PRINTS = 6  // newest unknown-face samples kept for enrollment
let faceCIContext = CIContext()

func featurePrintFloats(_ obs: VNFeaturePrintObservation) -> [Float] {
  guard obs.elementType == .float else { return [] }
  let n = obs.elementCount
  guard n > 0, obs.data.count >= n * MemoryLayout<Float>.size else { return [] }
  return obs.data.withUnsafeBytes { raw in
    Array(raw.bindMemory(to: Float.self).prefix(n))
  }
}

func l2Distance(_ a: [Float], _ b: [Float]) -> Double {
  guard !a.isEmpty, a.count == b.count else { return .infinity }
  var s = 0.0
  for i in 0..<a.count {
    let d = Double(a[i]) - Double(b[i])
    s += d * d
  }
  return s.squareRoot()
}

struct FaceGallery {
  struct Entry {
    let name: String
    let prints: [[Float]]
  }
  var entries: [Entry] = []
  var threshold: Double = 0.60

  static func load(_ path: String) -> FaceGallery? {
    guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
      let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    else { return nil }
    var g = FaceGallery()
    if let t = obj["threshold"] as? Double { g.threshold = t }
    for raw in (obj["faces"] as? [[String: Any]] ?? []) {
      guard let name = raw["name"] as? String, !name.isEmpty else { continue }
      var prints: [[Float]] = []
      for p in (raw["prints"] as? [[Any]] ?? []) {
        let f = p.compactMap { ($0 as? NSNumber)?.floatValue }
        if f.count >= 8 { prints.append(f) }
      }
      if !prints.isEmpty { g.entries.append(Entry(name: name, prints: prints)) }
    }
    return g
  }

  /// The closest name to a print (whatever its distance) and whether it is a match.
  func nearest(_ print: [Float]) -> (name: String, distance: Double, matched: Bool)? {
    var best: (String, Double)? = nil
    for e in entries {
      for p in e.prints {
        let d = l2Distance(print, p)
        if best == nil || d < best!.1 { best = (e.name, d) }
      }
    }
    guard let b = best else { return nil }
    return (b.0, b.1, b.1 <= threshold)
  }
}

/// The two eye centres in PIXEL coordinates of the image (CI space: origin
/// bottom-left). Landmark points are normalised within the face bounding box.
func faceEyes(_ obs: VNFaceObservation, width W: CGFloat, height H: CGFloat) -> (CGPoint, CGPoint)? {
  guard let lm = obs.landmarks else { return nil }
  let bb = obs.boundingBox
  func center(_ region: VNFaceLandmarkRegion2D?) -> CGPoint? {
    guard let pts = region?.normalizedPoints, !pts.isEmpty else { return nil }
    var x = 0.0, y = 0.0
    for p in pts {
      x += Double(p.x)
      y += Double(p.y)
    }
    let cx = x / Double(pts.count), cy = y / Double(pts.count)
    let nx = bb.origin.x + CGFloat(cx) * bb.width
    let ny = bb.origin.y + CGFloat(cy) * bb.height
    return CGPoint(x: nx * W, y: ny * H)
  }
  let left = center(lm.leftPupil) ?? center(lm.leftEye)
  let right = center(lm.rightPupil) ?? center(lm.rightEye)
  guard let l = left, let r = right else { return nil }
  return (l, r)
}

/// The eye-aligned face patch: eyes horizontal, midpoint at (0.5, FACE_EYE_Y),
/// eye separation FACE_EYE_SEP × patch — the same space for every face.
func alignedFacePatch(_ source: CIImage, eyes: (CGPoint, CGPoint)) -> CGImage? {
  let a = eyes.0, b = eyes.1
  let dx = Double(b.x - a.x), dy = Double(b.y - a.y)
  let d = hypot(dx, dy)
  guard d >= 4 else { return nil }
  let theta = atan2(dy, dx)
  let s = (Double(FACE_EYE_SEP) * Double(FACE_PATCH)) / d
  var t = CGAffineTransform.identity
  t = t.translatedBy(x: FACE_PATCH * 0.5, y: FACE_PATCH * FACE_EYE_Y)
  t = t.scaledBy(x: CGFloat(s), y: CGFloat(s))
  t = t.rotated(by: CGFloat(-theta))
  t = t.translatedBy(x: -((a.x + b.x) / 2), y: -((a.y + b.y) / 2))
  let rect = CGRect(x: 0, y: 0, width: FACE_PATCH, height: FACE_PATCH)
  let patch = source.transformed(by: t).cropped(to: rect)
  return faceCIContext.createCGImage(patch, from: rect)
}

func faceFeaturePrint(_ patch: CGImage) -> [Float]? {
  let handler = VNImageRequestHandler(cgImage: patch, orientation: .up, options: [:])
  let req = VNGenerateImageFeaturePrintRequest()
  req.revision = VNGenerateImageFeaturePrintRequestRevision2
  req.imageCropAndScaleOption = .scaleFill
  do {
    try handler.perform([req])
    if let obs = (req.results ?? []).first { return featurePrintFloats(obs) }
  } catch {
    return nil
  }
  return nil
}

struct FaceRead {
  let bbox: CGRect
  let size: Double
  let print: [Float]?
  let name: String?
  let distance: Double?

  var json: [String: Any] {
    var o: [String: Any] = [
      "size": (size * 1000).rounded() / 1000,
      "bbox": [
        "x": (Double(bbox.origin.x) * 1000).rounded() / 1000,
        "y": (Double(bbox.origin.y) * 1000).rounded() / 1000,
        "w": (Double(bbox.width) * 1000).rounded() / 1000,
        "h": (Double(bbox.height) * 1000).rounded() / 1000,
      ],
    ]
    if let name = name { o["name"] = name } else { o["name"] = NSNull() }
    if let distance = distance { o["distance"] = (distance * 1000).rounded() / 1000 }
    return o
  }
}

private func readFacesWith(_ handler: VNImageRequestHandler, ci: CIImage, gallery: FaceGallery)
  -> [FaceRead]
{
  let req = VNDetectFaceLandmarksRequest()
  try? handler.perform([req])
  let obs = (req.results ?? []) as [VNFaceObservation]
  guard !obs.isEmpty else { return [] }
  var out: [FaceRead] = []
  for f in obs {
    let bb = f.boundingBox
    var print: [Float]? = nil
    if let eyes = faceEyes(f, width: ci.extent.width, height: ci.extent.height),
      let patch = alignedFacePatch(ci, eyes: eyes)
    {
      print = faceFeaturePrint(patch)
    }
    var name: String? = nil
    var distance: Double? = nil
    if let p = print, let n = gallery.nearest(p) {
      distance = n.distance
      if n.matched { name = n.name }
    }
    out.append(FaceRead(bbox: bb, size: boxSize(bb), print: print, name: name, distance: distance))
  }
  // biggest face first
  return out.sorted { $0.size > $1.size }
}

/// Every face in the frame, with its identity print and the name it matched.
func readFaces(_ buffer: CVPixelBuffer, gallery: FaceGallery) -> [FaceRead] {
  let handler = VNImageRequestHandler(cvPixelBuffer: buffer, orientation: .up, options: [:])
  return readFacesWith(handler, ci: CIImage(cvPixelBuffer: buffer), gallery: gallery)
}

/// The same reading from a still image (no camera — the `identify` subcommand).
func readFaces(_ image: CGImage, gallery: FaceGallery) -> [FaceRead] {
  let handler = VNImageRequestHandler(cgImage: image, orientation: .up, options: [:])
  return readFacesWith(handler, ci: CIImage(cgImage: image), gallery: gallery)
}

func roundedPrint(_ p: [Float]) -> [Double] {
  p.map { (Double($0) * 10000).rounded() / 10000 }
}

// ── THE DEPTH MAP ───────────────────────────────────────────────────────────
// No MacBook camera carries a depth sensor, so the map comes from a monocular
// depth model: Apple's CoreML port of Depth Anything
// V2 (small, F16 — `apple/coreml-depth-anything-v2-small`, Apache-2.0).
//
// Input 518×392 image; output a 518×392 float16 relative-depth map where
// LARGER = NEARER (the model's inverse-depth convention). The helper
// normalises the map to 0…1 and writes it as a colour picture (cool far →
// warm near) — `depth.png` — plus its reading — `depth.json` — so the WEBCAM
// panel can paint the map over the camera picture.
//
// The model lives OUTSIDE the repo (`<root>/data/depth-models/…`, data/ is
// gitignored — 49 MB); `--model <path>` overrides the lookup. A missing model
// is NOT fatal to `watch`: the lens focus feed keeps running, depth is simply
// absent (one log line names it).

struct DepthReading {
  let at: String
  let width: Int
  let height: Int
  let min: Double
  let max: Double
  let mean: Double
  let center: Double
  let box: Double?

  static func round3(_ v: Double) -> Double { (v * 1000).rounded() / 1000 }

  var json: [String: Any] {
    var o: [String: Any] = [
      "at": at, "width": width, "height": height,
      "min": DepthReading.round3(min), "max": DepthReading.round3(max),
      "mean": DepthReading.round3(mean), "center": DepthReading.round3(center),
    ]
    if let b = box { o["box"] = DepthReading.round3(b) }
    return o
  }
}

/// One prediction: the normalised map (row 0 = top, 0 far … 1 near) + reading.
struct DepthResult {
  let map: [Float]
  let width: Int
  let height: Int
  let reading: DepthReading
}

final class DepthModel {
  private let model: MLModel
  private let inputName: String
  private let inputWidth: Int
  private let inputHeight: Int
  private let ciContext = CIContext()
  private let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!

  static let defaultPackage = "data/depth-models/DepthAnythingV2SmallF16.mlpackage"
  static let fetchRemedy =
    "download Apple's CoreML Depth Anything V2 Small (Apache-2.0): "
    + "https://huggingface.co/apple/coreml-depth-anything-v2-small → "
    + "DepthAnythingV2SmallF16.mlpackage into <root>/data/depth-models/"

  /// Where the model package is: the `--model` hint if it exists, else the
  /// repo's own `data/depth-models/DepthAnythingV2SmallF16.mlpackage`
  /// (`<root>` = four dirs up from plugins/camera-mac/bin/skysuit-camera).
  static func locate(_ hint: String?) -> String? {
    if let h = hint, FileManager.default.fileExists(atPath: h) { return h }
    let exe = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()
    let root =
      exe.deletingLastPathComponent()  // bin
      .deletingLastPathComponent()  // camera-mac
      .deletingLastPathComponent()  // plugins
      .deletingLastPathComponent()  // repo root
    let p = root.appendingPathComponent(defaultPackage).path
    return FileManager.default.fileExists(atPath: p) ? p : nil
  }

  init(packagePath: String) throws {
    let url = URL(fileURLWithPath: packagePath)
    let compiled: URL
    if url.pathExtension == "mlmodelc" {
      compiled = url
    } else {
      // compile once, cache beside the package (`…/DepthAnythingV2SmallF16.mlmodelc`)
      let cache = url.deletingPathExtension().appendingPathExtension("mlmodelc")
      if FileManager.default.fileExists(atPath: cache.path) {
        compiled = cache
      } else {
        let tmp = try MLModel.compileModel(at: url)
        try? FileManager.default.removeItem(at: cache)
        try FileManager.default.copyItem(at: tmp, to: cache)
        compiled = cache
      }
    }
    let cfg = MLModelConfiguration()
    cfg.computeUnits = .all
    let m = try MLModel(contentsOf: compiled, configuration: cfg)
    let name = m.modelDescription.inputDescriptionsByName.keys.first ?? "image"
    let c = m.modelDescription.inputDescriptionsByName[name]?.imageConstraint
    self.model = m
    self.inputName = name
    self.inputWidth = c?.pixelsWide ?? 518
    self.inputHeight = c?.pixelsHigh ?? 392
  }

  /// One frame (a camera pixel buffer) → depth map + reading. `box` is the
  /// object's Vision-normalised box (y UP, bottom-left origin) if there is one.
  func predict(buffer: CVPixelBuffer, at when: Date, box: CGRect? = nil) -> DepthResult? {
    predict(image: CIImage(cvPixelBuffer: buffer), at: when, box: box)
  }

  func predict(image inputImage: CIImage, at when: Date, box: CGRect? = nil) -> DepthResult? {
    let w = inputWidth, h = inputHeight
    let scaleX = CGFloat(w) / inputImage.extent.width
    let scaleY = CGFloat(h) / inputImage.extent.height
    var scaled = inputImage.transformed(by: CGAffineTransform(scaleX: scaleX, y: scaleY))
    scaled = scaled.transformed(
      by: CGAffineTransform(translationX: -scaled.extent.origin.x, y: -scaled.extent.origin.y))
    var pb: CVPixelBuffer?
    CVPixelBufferCreate(
      kCFAllocatorDefault, w, h, kCVPixelFormatType_32BGRA,
      [kCVPixelBufferCGImageCompatibilityKey: true, kCVPixelBufferCGBitmapContextCompatibilityKey: true]
        as CFDictionary, &pb)
    guard let buf = pb else { return nil }
    ciContext.render(scaled, to: buf, bounds: CGRect(x: 0, y: 0, width: w, height: h), colorSpace: colorSpace)
    guard let input = try? MLDictionaryFeatureProvider(dictionary: [inputName: MLFeatureValue(pixelBuffer: buf)]),
      let out = try? model.prediction(from: input),
      let db = out.featureValue(for: "depth")?.imageBufferValue
    else { return nil }

    let dw = CVPixelBufferGetWidth(db), dh = CVPixelBufferGetHeight(db)
    CVPixelBufferLockBaseAddress(db, .readOnly)
    defer { CVPixelBufferUnlockBaseAddress(db, .readOnly) }
    guard let raw = CVPixelBufferGetBaseAddress(db) else { return nil }
    let rowFloats = CVPixelBufferGetBytesPerRow(db) / MemoryLayout<Float>.size
    let fmt = CVPixelBufferGetPixelFormatType(db)
    var vals = [Float](repeating: 0, count: dw * dh)
    var mn = Float.infinity, mx = -Float.infinity
    if fmt == kCVPixelFormatType_OneComponent16Half {
      let base = raw.assumingMemoryBound(to: UInt16.self)
      let rowStride = CVPixelBufferGetBytesPerRow(db) / 2
      for y in 0..<dh {
        for x in 0..<dw {
          let v = Float(Float16(bitPattern: base[y * rowStride + x]))
          vals[y * dw + x] = v
          if v < mn { mn = v }
          if v > mx { mx = v }
        }
      }
    } else if fmt == kCVPixelFormatType_OneComponent32Float {
      let base = raw.assumingMemoryBound(to: Float.self)
      for y in 0..<dh {
        for x in 0..<dw {
          let v = base[y * rowFloats + x]
          vals[y * dw + x] = v
          if v < mn { mn = v }
          if v > mx { mx = v }
        }
      }
    } else {
      return nil
    }
    let span = max(1e-6, mx - mn)
    var map = [Float](repeating: 0, count: dw * dh)
    var sum = 0.0
    for i in 0..<map.count {
      let t = max(0, min(1, (vals[i] - mn) / span))
      map[i] = t
      sum += Double(t)
    }
    let cx = min(dw - 1, max(0, dw / 2)), cy = min(dh - 1, max(0, dh / 2))
    let center = Double(map[cy * dw + cx])
    var boxMean: Double? = nil
    if let bb = box {
      var bs = 0.0, bn = 0.0
      for y in 0..<dh {
        let nyBottom = 1 - (Double(y) + 0.5) / Double(dh)  // Vision y counts UP
        for x in 0..<dw {
          let nx = (Double(x) + 0.5) / Double(dw)
          if nx >= Double(bb.minX) && nx <= Double(bb.maxX) && nyBottom >= Double(bb.minY)
            && nyBottom <= Double(bb.maxY)
          {
            bs += Double(map[y * dw + x])
            bn += 1
          }
        }
      }
      if bn > 0 { boxMean = bs / bn }
    }
    let reading = DepthReading(
      at: iso(when), width: dw, height: dh, min: Double(mn), max: Double(mx),
      mean: sum / Double(max(1, map.count)), center: center, box: boxMean)
    return DepthResult(map: map, width: dw, height: dh, reading: reading)
  }

  /// 0 far → 1 near mapped to a cool→warm colour ramp (indigo → blue → teal →
  /// yellow-green → yellow → orange → red).
  static let ramp: [(Float, Float, Float, Float)] = [
    (0.00, 30, 20, 95), (0.25, 22, 75, 185), (0.45, 0, 170, 170), (0.62, 95, 200, 80),
    (0.78, 250, 225, 60), (0.90, 250, 140, 40), (1.00, 225, 40, 50),
  ]

  static func color(_ t: Float) -> (UInt8, UInt8, UInt8) {
    let x = max(0, min(1, t)) * Float(ramp.count - 1)
    let i = min(ramp.count - 2, Int(x))
    let f = x - Float(i)
    let a = ramp[i], b = ramp[i + 1]
    return (
      UInt8((a.1 + (b.1 - a.1) * f).rounded()),
      UInt8((a.2 + (b.2 - a.2) * f).rounded()),
      UInt8((a.3 + (b.3 - a.3) * f).rounded())
    )
  }

  /// The depth map as a PNG (one pixel per map sample, top row = row 0).
  @discardableResult
  static func writeDepthPNG(_ map: [Float], width: Int, height: Int, to path: String) -> Bool {
    var px = [UInt8](repeating: 0, count: width * height * 4)
    for i in 0..<(width * height) {
      let (r, g, b) = color(map[i])
      px[i * 4] = r
      px[i * 4 + 1] = g
      px[i * 4 + 2] = b
      px[i * 4 + 3] = 255
    }
    guard let provider = CGDataProvider(data: Data(px) as CFData),
      let img = CGImage(
        width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
        provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    else { return false }
    let url = URL(fileURLWithPath: path)
    try? FileManager.default.createDirectory(
      at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    guard let dest = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil)
    else { return false }
    CGImageDestinationAddImage(dest, img, nil)
    return CGImageDestinationFinalize(dest)
  }
}

// ── CAPTURE ─────────────────────────────────────────────────────────────────

final class Grabber: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
  private let session = AVCaptureSession()
  private let queue = DispatchQueue(label: "skysuit.camera")
  private let lock = NSLock()
  private var handler: ((CVPixelBuffer) -> Void)?
  private(set) var deviceName = ""
  private(set) var deviceID = ""

  func start(hint: String?, onFrame: @escaping (CVPixelBuffer) -> Void) {
    guard let device = pickDevice(hint) else {
      fail(CameraError(code: "no-camera", message: "no video camera found on this Mac"))
    }
    deviceName = device.localizedName
    deviceID = device.uniqueID
    session.beginConfiguration()
    session.sessionPreset = .high
    do {
      let input = try AVCaptureDeviceInput(device: device)
      if session.canAddInput(input) { session.addInput(input) }
    } catch {
      fail(CameraError(code: "failed", message: "cannot open \(device.localizedName): \(error.localizedDescription)"))
    }
    let output = AVCaptureVideoDataOutput()
    output.alwaysDiscardsLateVideoFrames = true
    output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
    output.setSampleBufferDelegate(self, queue: queue)
    if session.canAddOutput(output) { session.addOutput(output) }
    session.commitConfiguration()
    lock.lock()
    handler = onFrame
    lock.unlock()
    session.startRunning()
  }

  func stop() {
    session.stopRunning()
  }

  func captureOutput(
    _ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection
  ) {
    guard let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
    lock.lock()
    let h = handler
    lock.unlock()
    h?(buffer)
  }
}

/// Write a CVPixelBuffer to PNG (optionally downscaled to maxWidth), atomically.
@discardableResult
func writePNG(_ buffer: CVPixelBuffer, to path: String, maxWidth: Int = 0) -> (Int, Int) {
  let ci = CIImage(cvPixelBuffer: buffer)
  let w = ci.extent.width
  let h = ci.extent.height
  var outW = w
  var outH = h
  var img = ci
  if maxWidth > 0 && w > CGFloat(maxWidth) {
    let s = CGFloat(maxWidth) / w
    outW = CGFloat(maxWidth)
    outH = (h * s).rounded()
    img = ci.transformed(by: CGAffineTransform(scaleX: s, y: s))
  }
  guard let cg = CIContext().createCGImage(img, from: CGRect(x: 0, y: 0, width: outW, height: outH))
  else { return (0, 0) }
  let rep = NSBitmapImageRep(cgImage: cg)
  guard let png = rep.representation(using: .png, properties: [:]) else { return (0, 0) }
  let url = URL(fileURLWithPath: path)
  try? FileManager.default.createDirectory(
    at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
  do {
    try png.write(to: url, options: .atomic)
  } catch {
    return (0, 0)
  }
  return (Int(outW), Int(outH))
}

func writeJSON(_ obj: Any, to path: String) {
  guard let data = try? JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys]) else { return }
  let url = URL(fileURLWithPath: path)
  try? FileManager.default.createDirectory(
    at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
  try? data.write(to: url, options: .atomic)
}

/// One frame: start the camera, wait for the first buffer, stop.
func grabOne(hint: String?, timeout: Double) -> (CVPixelBuffer, Grabber) {
  let g = Grabber()
  let sem = DispatchSemaphore(value: 0)
  final class Box: @unchecked Sendable {
    var buf: CVPixelBuffer?
    var fired = false
  }
  let box = Box()
  g.start(hint: hint) { buf in
    if !box.fired {
      box.fired = true
      box.buf = buf
      sem.signal()
    }
  }
  _ = sem.wait(timeout: .now() + timeout)
  g.stop()
  guard let buf = box.buf else {
    fail(CameraError(code: "failed", message: "no frame arrived within \(Int(timeout)) s"))
  }
  return (buf, g)
}

// ── CLI ─────────────────────────────────────────────────────────────────────

@main
struct CameraCLI {
  static func main() {
    let args = Array(CommandLine.arguments.dropFirst())
    guard let cmd = args.first else {
      fail(
        CameraError(
          code: "usage",
          message:
            "usage: skysuit-camera devices | permissions | frame --out <png> [--max-width N] [--camera <name>] | presence [--camera <name>] [--faces <faces.json>] | identify --image <png|jpg> [--faces <faces.json>] [--with-print] | depth [--input <png>] --out <png> [--json <json>] [--model <path>] | watch --lens <lens.json> [--frame <png>] [--presence <json>] [--faces <faces.json>] [--unknown-face <json>] [--depth <png>] [--depth-json <json>] [--depth-every-ms N] [--model <path>] [--interval-ms N] [--frame-every-ms N] [--camera <name>]"
        ))
    }
    let hint = opt("camera", args)

    switch cmd {
    case "devices":
      let list = videoDevices().map { d -> [String: Any] in
        [
          "name": d.localizedName, "uniqueId": d.uniqueID, "model": d.modelID,
          "connected": d.isConnected,
        ]
      }
      emit(["devices": list, "permission": authLabel(AVCaptureDevice.authorizationStatus(for: .video))])

    case "permissions":
      emit(["camera": authLabel(AVCaptureDevice.authorizationStatus(for: .video))])

    case "frame":
      authorize()
      guard let out = opt("out", args) else {
        fail(CameraError(code: "usage", message: "frame needs --out <png>"))
      }
      let maxWidth = Int(opt("max-width", args) ?? "0") ?? 0
      let (buf, g) = grabOne(hint: hint, timeout: 8)
      let (w, h) = writePNG(buf, to: out, maxWidth: maxWidth)
      guard w > 0 else {
        fail(CameraError(code: "failed", message: "could not write \(out)"))
      }
      emit([
        "at": iso(), "path": out, "width": w, "height": h, "camera": g.deviceName,
        "bytes": (try? FileManager.default.attributesOfItem(atPath: out)[.size] as? Int) ?? 0,
      ])

    case "presence":
      authorize()
      let (buf, g) = grabOne(hint: hint, timeout: 8)
      var p = analyze(buf).json
      p["camera"] = g.deviceName
      let pg = opt("faces", args).flatMap { FaceGallery.load($0) } ?? FaceGallery()
      let faces = readFaces(buf, gallery: pg)
      p["people"] = faces.map { $0.json }
      p["who"] = faces.first?.name ?? NSNull()
      emit(p)

    case "identify":
      // FACE IDENTITY from a still image (no camera — tests / debugging):
      // prints the faces read from the image, named against --faces <faces.json>.
      guard let img = opt("image", args) else {
        fail(
          CameraError(
            code: "usage",
            message: "identify needs --image <png|jpg> (optional: --faces <faces.json> · --with-print)"))
      }
      guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: img) as CFURL, nil),
        let cg = CGImageSourceCreateImageAtIndex(src, 0, nil)
      else {
        fail(CameraError(code: "failed", message: "cannot read image \(img)"))
      }
      let g = opt("faces", args).flatMap { FaceGallery.load($0) } ?? FaceGallery()
      let faces = readFaces(cg, gallery: g)
      var list: [[String: Any]] = []
      for f in faces {
        var o = f.json
        if hasFlag("with-print", args), let p = f.print { o["print"] = roundedPrint(p) }
        list.append(o)
      }
      emit(["at": iso(), "image": img, "people": list, "who": faces.first?.name ?? NSNull()])

    case "depth":
      let out = opt("out", args)
      guard let out else {
        fail(
          CameraError(
            code: "usage",
            message: "depth needs --out <png> (optional: --input <png> (a still, no camera) · --json <json> · --model <path>)"
          ))
      }
      guard let mp = DepthModel.locate(opt("model", args)) else {
        fail(
          CameraError(
            code: "depth-model",
            message: "no depth model on disk — a monocular depth model is needed for the depth map",
            remedy: DepthModel.fetchRemedy))
      }
      let dm: DepthModel
      do {
        dm = try DepthModel(packagePath: mp)
      } catch {
        fail(
          CameraError(
            code: "failed", message: "cannot load the depth model: \(error.localizedDescription)",
            remedy: DepthModel.fetchRemedy))
      }
      var ci: CIImage
      var box: CGRect? = nil
      if let input = opt("input", args) {
        guard let img = CIImage(contentsOf: URL(fileURLWithPath: input)) else {
          fail(CameraError(code: "failed", message: "cannot read \(input)"))
        }
        ci = img
      } else {
        authorize()
        let (buf, _) = grabOne(hint: hint, timeout: 8)
        ci = CIImage(cvPixelBuffer: buf)
        box = analyze(buf).bbox
      }
      guard let r = dm.predict(image: ci, at: Date(), box: box) else {
        fail(CameraError(code: "failed", message: "the depth model returned no map"))
      }
      guard DepthModel.writeDepthPNG(r.map, width: r.width, height: r.height, to: out) else {
        fail(CameraError(code: "failed", message: "could not write \(out)"))
      }
      if let jp = opt("json", args) { writeJSON(r.reading.json, to: jp) }
      var o = r.reading.json
      o["path"] = out
      o["model"] = (mp as NSString).lastPathComponent
      o["ramp"] = "near=warm (red) .. far=cool (indigo)"
      emit(o)

    case "watch":
      guard let lens = opt("lens", args) ?? opt("lens-file", args) else {
        fail(CameraError(code: "usage", message: "watch needs --lens <lens.json>"))
      }
      // THE WEBCAM PREFERENCE IS THE CAPTURE GATE: the
      // app's <data>/camera/enabled.json decides whether the host camera captures —
      // the active-listening master (mute.json) no longer stops the watch (the
      // per-stream model): the VM buddy's relay and the host HUD see the room
      // while the suit is muted. The app terminates this helper when the preference
      // goes off; the guard timer below still releases the camera when its parent
      // is gone.
      authorize()
      let framePath = opt("frame", args)
      let presencePath = opt("presence", args)
      let depthPath = opt("depth", args)
      let depthJSONPath = opt("depth-json", args)
      let depthEveryMs = max(150, Int(opt("depth-every-ms", args) ?? "900") ?? 900)
      let intervalMs = max(150, Int(opt("interval-ms", args) ?? "900") ?? 900)
      let frameEveryMs = Int(opt("frame-every-ms", args) ?? "1000") ?? 1000
      let maxWidth = Int(opt("max-width", args) ?? "640") ?? 640

      // the depth model: optional — a missing model never stops the focus feed
      var depthModel: DepthModel? = nil
      if depthPath != nil || depthJSONPath != nil {
        if let mp = DepthModel.locate(opt("model", args)) {
          do {
            depthModel = try DepthModel(packagePath: mp)
            print("camera-watch depth model \(mp)")
          } catch {
            print("camera-watch depth model failed: \(error.localizedDescription)")
          }
        } else {
          print("camera-watch depth model missing — \(DepthModel.fetchRemedy)")
        }
        fflush(stdout)
      }

      // FACE IDENTITY: the gallery + the unknown-face enroll file live in the
      // camera data dir (beside --presence). The gallery is re-read when its
      // mtime changes — a newly enrolled name is picked up without a restart.
      let cameraDir =
        presencePath.map { ($0 as NSString).deletingLastPathComponent }
        ?? (lens as NSString).deletingLastPathComponent
      let facesPath = opt("faces", args) ?? cameraDir + "/faces.json"
      let unknownFacePath = opt("unknown-face", args) ?? cameraDir + "/unknown-face.json"
      var gallery = FaceGallery.load(facesPath) ?? FaceGallery()
      var galleryMtime =
        (try? FileManager.default.attributesOfItem(atPath: facesPath))?[.modificationDate] as? Date
      var unknownPrints: [[Float]] = []
      var unknownLastAt = Date.distantPast
      var unknownSeenAt = Date.distantPast
      if !gallery.entries.isEmpty {
        print("camera-watch faces: \(gallery.entries.map { $0.name }.joined(separator: ", ")) (threshold \(gallery.threshold))")
        fflush(stdout)
      }

      let g = Grabber()
      let lock = NSLock()
      var lastProcess = Date.distantPast
      var lastFrame = Date.distantPast
      var lastDepth = Date.distantPast
      var lastDepthLoggedAt = Date.distantPast
      var lastDepthLogged = -1.0
      var smooth: Double? = nil
      var lastLogged = -1.0
      var frames = 0

      g.start(hint: hint) { buf in
        lock.lock()
        let now = Date()
        let due = now.timeIntervalSince(lastProcess) * 1000 >= Double(intervalMs)
        if !due {
          lock.unlock()
          return
        }
        let since = now.timeIntervalSince(lastProcess)
        let dt = (since.isFinite && since > 0 && since < 5) ? since : 0.9
        lastProcess = now
        lock.unlock()

        let p = analyze(buf)
        // faces + identity (the gallery reloads when scripts/skysuit-face.mjs writes it)
        if let m = (try? FileManager.default.attributesOfItem(atPath: facesPath))?[.modificationDate]
          as? Date, m != galleryMtime
        {
          galleryMtime = m
          if let g2 = FaceGallery.load(facesPath) {
            gallery = g2
            print(
              "camera-watch \(iso()) faces reloaded: \(g2.entries.map { $0.name }.joined(separator: ", "))"
            )
            fflush(stdout)
          }
        }
        let faces = readFaces(buf, gallery: gallery)
        lock.lock()
        let next = CameraFocus.smooth(smooth ?? p.focus, p.focus, dt: dt)
        smooth = next
        let prevLogged = lastLogged
        let shouldLog = abs(next - prevLogged) >= 0.03
        if shouldLog { lastLogged = next }
        let frameDue = framePath != nil && now.timeIntervalSince(lastFrame) * 1000 >= Double(frameEveryMs)
        if frameDue { lastFrame = now }
        let depthDue =
          depthModel != nil && depthPath != nil
          && now.timeIntervalSince(lastDepth) * 1000 >= Double(depthEveryMs)
        if depthDue { lastDepth = now }
        lock.unlock()

        // the lens focus feed the Skysuit app watches (LensFocusController)
        writeJSON(["at": iso(now), "focus": (next * 1000).rounded() / 1000], to: lens)
        var pj = p.json
        pj["focus"] = (next * 1000).rounded() / 1000
        pj["focusRaw"] = (p.focus * 1000).rounded() / 1000
        pj["camera"] = g.deviceName
        pj["people"] = faces.map { $0.json }
        pj["who"] = faces.first?.name ?? NSNull()
        if let pp = presencePath { writeJSON(pj, to: pp) }
        // an UNMATCHED face's prints → the enroll file (the name is given to these)
        if let u = faces.first(where: { $0.name == nil && $0.print != nil }) {
          if now.timeIntervalSince(unknownSeenAt) > 2.5 {
            unknownPrints = []
            unknownLastAt = Date.distantPast
          }
          unknownSeenAt = now
          if unknownPrints.isEmpty || now.timeIntervalSince(unknownLastAt) >= 0.8 {
            unknownLastAt = now
            if let pr = u.print { unknownPrints.append(pr) }
            if unknownPrints.count > FACE_UNKNOWN_PRINTS {
              unknownPrints.removeFirst(unknownPrints.count - FACE_UNKNOWN_PRINTS)
            }
            writeJSON(
              [
                "at": iso(now),
                "bbox": [
                  "x": (Double(u.bbox.origin.x) * 1000).rounded() / 1000,
                  "y": (Double(u.bbox.origin.y) * 1000).rounded() / 1000,
                  "w": (Double(u.bbox.width) * 1000).rounded() / 1000,
                  "h": (Double(u.bbox.height) * 1000).rounded() / 1000,
                ],
                "prints": unknownPrints.map { roundedPrint($0) },
              ], to: unknownFacePath)
          }
        }
        if frameDue, let fp = framePath { writePNG(buf, to: fp, maxWidth: maxWidth) }
        if depthDue, let dm = depthModel, let dp = depthPath {
          if let r = dm.predict(buffer: buf, at: now, box: p.bbox) {
            DepthModel.writeDepthPNG(r.map, width: r.width, height: r.height, to: dp)
            if let jp = depthJSONPath { writeJSON(r.reading.json, to: jp) }
            let c = r.reading.center
            lock.lock()
            let logIt =
              abs(c - lastDepthLogged) >= 0.05
              || now.timeIntervalSince(lastDepthLoggedAt) >= 5
            if logIt {
              lastDepthLogged = c
              lastDepthLoggedAt = now
            }
            lock.unlock()
            if logIt {
              let boxText = r.reading.box.map { String(format: " box=%.2f", $0) } ?? ""
              print(
                "camera-depth \(r.reading.at) mean=\(String(format: "%.2f", r.reading.mean)) centre=\(String(format: "%.2f", c))\(boxText)"
              )
              fflush(stdout)
            }
          }
        }
        if shouldLog {
          let kind = p.kind ?? "none"
          print("camera-focus \(iso(now)) focus=\(String(format: "%.2f", next)) raw=\(String(format: "%.2f", p.focus)) object=\(kind) size=\(String(format: "%.2f", p.size))")
          fflush(stdout)
        }
        frames += 1
      }

      // THE WATCH SELF-RELEASES — an orphaned helper must not hold the camera.
      // Turning Listening Mode off stopped the in-window indication but the macOS
      // camera-in-use dot stayed — five helpers
      // orphaned by killed/relaunched app instances were still capturing. The app
      // terminates its own helper on webcam-off/quit; this is the backstop for the kill path
      // (SIGKILL, a rebuild's relaunch): parent gone (ppid 1) ⇒ exit, releasing the camera.
      let guardTimer = DispatchSource.makeTimerSource(queue: .main)
      guardTimer.schedule(deadline: .now() + 1.0, repeating: 1.0)
      guardTimer.setEventHandler {
        if getppid() == 1 {
          print("camera-watch \(iso()) parent gone — exiting (orphan)")
          fflush(stdout)
          exit(0)
        }
      }
      guardTimer.resume()

      // run until killed (launchd KeepAlive)
      print("camera-watch \(iso()) started camera=\(g.deviceName) interval=\(intervalMs)ms lens=\(lens)")
      fflush(stdout)
      dispatchMain()

    default:
      fail(CameraError(code: "usage", message: "unknown subcommand '\(cmd)'"))
    }
  }
}
