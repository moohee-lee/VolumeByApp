// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "VolumeByApp",
    platforms: [.macOS("14.2")],
    targets: [
        .target(name: "MixerDSP"),
        .executableTarget(name: "VolumeByApp", dependencies: ["MixerDSP"]),
        .testTarget(name: "VolumeByAppTests", dependencies: ["VolumeByApp", "MixerDSP"]),
    ]
)
