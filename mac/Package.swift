// swift-tools-version: 6.0
// Hodhod for macOS: a native window on Hodhod's local server (the same server the web app uses).
import PackageDescription

let package = Package(
    name: "Hodhod",
    platforms: [.macOS(.v15)],
    targets: [
        .executableTarget(
            name: "Hodhod",
            path: "Sources/Hodhod",
            swiftSettings: [.swiftLanguageMode(.v5)]
        )
    ]
)
