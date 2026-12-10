// swift-tools-version: 6.0
// Hoopoe for macOS: a native window on Hoopoe's local server (the same server the web app uses).
import PackageDescription

let package = Package(
    name: "Hoopoe",
    platforms: [.macOS(.v15)],
    targets: [
        .executableTarget(
            name: "Hoopoe",
            path: "Sources/Hoopoe",
            swiftSettings: [.swiftLanguageMode(.v5)]
        )
    ]
)
