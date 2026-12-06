// swift-tools-version: 5.9
import PackageDescription
let package = Package(name: "LyricFloat", platforms: [.macOS(.v13)], products: [
    .executable(name: "LyricFloat", targets: ["LyricFloat"]),
    .executable(name: "MusicWatcher", targets: ["MusicWatcher"]),
    .executable(name: "LyricCoreChecks", targets: ["LyricCoreChecks"])
], targets: [
    .target(name: "LyricCore"),
    .target(name: "LyricFollowSupport"),
    .executableTarget(name: "MusicWatcher", dependencies: ["LyricCore", "LyricFollowSupport"]),
    .executableTarget(name: "LyricFloat", dependencies: ["LyricCore", "LyricFollowSupport"]),
    .executableTarget(name: "LyricCoreChecks", dependencies: ["LyricCore"], path: "Tests/LyricCoreTests"),
    .testTarget(name: "LyricsServiceTests", dependencies: ["LyricFloat"])
])
