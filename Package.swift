// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "openballern",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "openballern", targets: ["OpenZwift"])],
    dependencies: [
        .package(url: "https://github.com/livekit/client-sdk-swift.git", exact: "2.21.0"),
        .package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.11.0")
    ],
    targets: [
        .executableTarget(name: "OpenZwift", dependencies: [
            .product(name: "LiveKit", package: "client-sdk-swift"),
            .product(name: "Sparkle", package: "Sparkle")
        ], exclude: ["Scene/UltraRide.swift", "Scene/UltraScenery.swift"], linkerSettings: [
            .unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])
        ]),
        .testTarget(name: "OpenZwiftTests", dependencies: ["OpenZwift"], exclude: ["UltraRideTests.swift"])
    ]
)
