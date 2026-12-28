// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "LightDesk",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [.library(name: "LightDeskKit", targets: ["LightDeskKit"])],
    targets: [
        .target(name: "LightDeskCore"),
        .target(name: "LightDeskKit", dependencies: ["LightDeskCore"]),
        .testTarget(name: "LightDeskCoreTests", dependencies: ["LightDeskCore"]),
    ]
)
