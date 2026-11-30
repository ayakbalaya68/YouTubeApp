// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "YouTubeApp",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "YouTubeApp", path: "Sources/YouTubeApp")
    ]
)
