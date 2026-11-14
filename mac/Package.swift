// swift-tools-version: 6.0
// Ibid. for macOS: a native window on Ibid.'s local server (the same server the web app uses).
import PackageDescription

let package = Package(
    name: "Ibid",
    platforms: [.macOS(.v15)],
    targets: [
        .executableTarget(
            name: "Ibid",
            path: "Sources/Ibid",
            swiftSettings: [.swiftLanguageMode(.v5)]
        )
    ]
)
