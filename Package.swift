// swift-tools-version:5.9
import PackageDescription

// Protocol shared by the iPhone and the Mac. The Mac app adds it as a dependency.
let package = Package(
  name: "ScreenshotNoteLink",
  platforms: [.macOS(.v13), .iOS(.v17)],
  products: [
    .library(name: "ScreenshotNoteLink", targets: ["ScreenshotNoteLink"]),
    .executable(name: "snlink-demo-mac", targets: ["snlink-demo-mac"]),
    .executable(name: "snlink-demo-phone", targets: ["snlink-demo-phone"]),
  ],
  targets: [
    .target(name: "ScreenshotNoteLink"),
    .executableTarget(name: "snlink-demo-mac", dependencies: ["ScreenshotNoteLink"]),
    .executableTarget(name: "snlink-demo-phone", dependencies: ["ScreenshotNoteLink"]),
    .testTarget(name: "ScreenshotNoteLinkTests", dependencies: ["ScreenshotNoteLink"]),
  ],
  swiftLanguageVersions: [.v5]
)
