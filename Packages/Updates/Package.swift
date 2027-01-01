// swift-tools-version: 6.4
import PackageDescription

let package = Package(
    name: "Updates",
    platforms: [.macOS(.v27)],
    products: [.library(name: "Updates", targets: ["Updates"])],
    dependencies: [
        .package(path: "../Core"),
    ],
    targets: [
        .target(name: "Updates", dependencies: [.product(name: "Core", package: "Core")]),
        .testTarget(name: "UpdatesTests", dependencies: ["Updates"]),
    ]
)
