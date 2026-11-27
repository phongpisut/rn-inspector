// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "RNInspector",
    platforms: [.macOS(.v15)],
    targets: [
        .executableTarget(
            name: "RNInspector",
            path: "Sources/RNInspector",
            swiftSettings: [.swiftLanguageMode(.v5)]
        )
    ]
)
