// swift-tools-version: 6.4
import PackageDescription

// The core and every consumer of its view types need `Lifetimes`
// (`@_lifetime`, `~Escapable` results). `Embedded` is NOT enabled here:
// host tests run the full runtime; embedded images are built by
// `Scripts/build-embedded.sh`, which passes `Embedded` and the target triple.
let lifetimes: [SwiftSetting] = [.enableExperimentalFeature("Lifetimes")]

let package = Package(
    name: "FlatBuffersEmbedded",
    platforms: [.macOS(.v26)],
    products: [
        .library(name: "FlatBuffersEmbedded", targets: ["FlatBuffersCore"]),
    ],
    targets: [
        .target(
            name: "FlatBuffersCore",
            swiftSettings: lifetimes
        ),
        // Hand-written bindings for Integration/Schema/Telemetry.fbs in the
        // shape the generator will emit; a separate module, so they can use
        // the public core API only.
        .target(
            name: "TelemetryBindings",
            dependencies: ["FlatBuffersCore"],
            path: "Integration/Schema",
            exclude: ["Evolution", "Telemetry.fbs", "UnionVector.fbs", "Fields.fbs", "Collections.fbs", "Sample.fbs"],
            sources: ["TelemetryBindings.swift"],
            swiftSettings: lifetimes
        ),
        // Verification schemas of the official fixtures.
        .target(
            name: "FixtureSchemas",
            dependencies: ["FlatBuffersCore", "TelemetryBindings"],
            path: "Integration/Fixtures",
            swiftSettings: lifetimes
        ),
        // Corrupted messages, shared by the host tests and the target images.
        .target(
            name: "MutationCorpus",
            dependencies: ["FlatBuffersCore", "TelemetryBindings", "FixtureSchemas"],
            path: "Integration/Corpus",
            swiftSettings: lifetimes
        ),
        .testTarget(
            name: "FlatBuffersCoreTests",
            dependencies: ["FlatBuffersCore", "TelemetryBindings", "FixtureSchemas", "MutationCorpus"],
            swiftSettings: lifetimes
        ),
    ],
    swiftLanguageModes: [.v6]
)
