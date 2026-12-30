// swift-tools-version: 5.9
import PackageDescription

#if os(macOS) && arch(arm64)
let coachTargets: [Target] = [
    .binaryTarget(name: "llama",
        url: "https://github.com/ggml-org/llama.cpp/releases/download/b13368/llama-b13368-xcframework.zip",
        checksum: "00ecc2c07b9f3c8fbbc428015e11757b431eec126ef8761b5f67dc18fa40fef6")
]
let coachDependencies: [Target.Dependency] = ["llama"]
#else
let coachTargets: [Target] = []
let coachDependencies: [Target.Dependency] = []
#endif

let package = Package(
    name: "openballern",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "openballern", targets: ["OpenZwift"])],
    dependencies: [
        .package(url: "https://github.com/livekit/client-sdk-swift.git", exact: "2.21.0"),
        .package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.11.0")
    ],
    targets: coachTargets + [
        .executableTarget(name: "OpenZwift", dependencies: coachDependencies + [
            .product(name: "LiveKit", package: "client-sdk-swift"),
            .product(name: "Sparkle", package: "Sparkle")
        ], linkerSettings: [
            .unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])
        ]),
        .testTarget(name: "OpenZwiftTests", dependencies: ["OpenZwift"])
    ]
)
