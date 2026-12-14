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
        .testTarget(
            name: "FlatBuffersCoreTests",
            dependencies: ["FlatBuffersCore"],
            swiftSettings: lifetimes
        ),
    ],
    swiftLanguageModes: [.v6]
)
