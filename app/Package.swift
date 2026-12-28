// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "PoE2Boost",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(name: "PoE2Boost", path: "Sources/PoE2Boost")
    ]
)
