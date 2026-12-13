// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "openballern",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "openballern", targets: ["OpenZwift"])],
    targets: [
        .executableTarget(name: "OpenZwift"),
        .testTarget(name: "OpenZwiftTests", dependencies: ["OpenZwift"])
    ]
)
