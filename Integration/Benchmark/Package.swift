// swift-tools-version: 6.4
import PackageDescription

// A package of its own, so that the library does not depend on Google's.
// Run it with `sh Scripts/benchmark.sh`; the first run downloads
// google/flatbuffers. Shared sources are symbolic links into Integration/.
let lifetimes: [SwiftSetting] = [.enableExperimentalFeature("Lifetimes")]
let core: Target.Dependency = .product(name: "FlatBuffersEmbedded", package: "FlatBuffersEmbedded")

let package = Package(
    name: "Benchmark",
    platforms: [.macOS(.v26)],
    dependencies: [
        .package(name: "FlatBuffersEmbedded", path: "../.."),
        .package(url: "https://github.com/google/flatbuffers.git", exact: "25.9.23"),
    ],
    targets: [
        .target(name: "TelemetryBindings", dependencies: [core], swiftSettings: lifetimes),
        .target(name: "FixtureSchemas", dependencies: [core, "TelemetryBindings"], swiftSettings: lifetimes),
        .executableTarget(
            name: "Benchmark",
            dependencies: [
                core, "TelemetryBindings", "FixtureSchemas",
                .product(name: "FlatBuffers", package: "flatbuffers"),
            ],
            swiftSettings: lifetimes
        ),
    ],
    swiftLanguageModes: [.v6]
)
