// swift-tools-version:5.9
import PackageDescription

/// Skysuit — the macOS app.
///
/// SwiftPM and no `.xcodeproj` on purpose: this box has the Command Line Tools
/// and no Xcode, and `swift build` + `Scripts/build-app.sh` is the same shape
/// the companion app ships with.
let package = Package(
  name: "Skysuit",
  platforms: [.macOS(.v13)],
  products: [
    .executable(name: "skysuit", targets: ["SkysuitApp"])
  ],
  targets: [
    .executableTarget(name: "SkysuitApp", path: "Sources/SkysuitApp"),
    .testTarget(name: "SkysuitAppTests", dependencies: ["SkysuitApp"], path: "Tests/SkysuitAppTests")
  ]
)
