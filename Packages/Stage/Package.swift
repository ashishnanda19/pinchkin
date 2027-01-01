// swift-tools-version: 6.4
import PackageDescription

let package = Package(
    name: "Stage",
    platforms: [.macOS(.v27)],
    products: [.library(name: "Stage", targets: ["Stage"])],
    dependencies: [
        .package(path: "../Core"),
        .package(path: "../DesignSystem"),
        .package(path: "../NowPlaying"),
    ],
    targets: [
        .target(name: "Stage", dependencies: [.product(name: "Core", package: "Core"), .product(name: "DesignSystem", package: "DesignSystem"), .product(name: "NowPlaying", package: "NowPlaying")]),
        .testTarget(name: "StageTests", dependencies: ["Stage"]),
    ]
)
