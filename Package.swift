// swift-tools-version: 5.9

import PackageDescription

let package = Package(
    name: "SidepanelCore",
    platforms: [.iOS(.v17), .macOS(.v13)],
    products: [.library(name: "SidepanelCore", targets: ["SidepanelCore"])],
    targets: [
        .target(name: "SidepanelCore"),
        .testTarget(name: "SidepanelCoreTests", dependencies: ["SidepanelCore"])
    ]
)
