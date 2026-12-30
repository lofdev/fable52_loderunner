// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "GlimmerDeep",
    platforms: [.macOS(.v12)],
    targets: [
        .executableTarget(name: "GlimmerDeep", path: "Sources/GlimmerDeep")
    ]
)
