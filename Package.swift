// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "TalkReport",
    platforms: [.macOS(.v14)],
    dependencies: [.package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.9.6"), .package(name: "AppUpdates", path: "shared/updates")],
    targets: [
        .executableTarget(name: "TalkReport", dependencies: [.product(name: "Sparkle", package: "Sparkle"), .product(name: "AppUpdates", package: "AppUpdates")])
    ]
)
