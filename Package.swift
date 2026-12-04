// swift-tools-version:5.10
import PackageDescription

// Sdílený protokol mezi iPhonem a Macem. Mac appka ho přidá jako závislost.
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
