// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Macflix",
    platforms: [.macOS(.v12)],
    targets: [
        .executableTarget(name: "Macflix", path: "Sources/Macflix")
    ]
)
