// swift-tools-version: 6.0
import PackageDescription

// Keep Phonon's macOS 15 requirement local to the optional speech helper.
// The ride app and its system voices still run on macOS 14.
let package = Package(
    name: "CoachVoice",
    platforms: [.macOS(.v15)],
    dependencies: [.package(url: "https://github.com/gradium-ai/xn-ptts.git", exact: "0.10.2")],
    targets: [
        .executableTarget(name: "CoachVoice", dependencies: [
            .product(name: "ptts", package: "xn-ptts")
        ], path: "Sources")
    ]
)
