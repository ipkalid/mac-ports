// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MacPorts",
    platforms: [.macOS(.v15)],
    targets: [
        .executableTarget(
            name: "MacPorts",
            path: "Sources/MacPorts",
            swiftSettings: [.swiftLanguageMode(.v5)]
        )
    ]
)
