// swift-tools-version: 5.9
import PackageDescription

// One module on purpose. Split up, the engine's names can clash with Apple's
// (SwiftUI has a LibraryItem too), and the app won't build.
let package = Package(
    name: "LightDesk",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [.library(name: "LightDeskKit", targets: ["LightDeskKit"])],
    targets: [
        .target(name: "LightDeskKit"),
        .testTarget(name: "LightDeskKitTests", dependencies: ["LightDeskKit"]),
    ]
)
