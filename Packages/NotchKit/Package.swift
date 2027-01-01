// swift-tools-version: 6.4
import PackageDescription

let package = Package(
    name: "NotchKit",
    platforms: [.macOS(.v27)],
    products: [.library(name: "NotchKit", targets: ["NotchKit"])],
    dependencies: [
        .package(path: "../Core"),
        .package(path: "../DesignSystem"),
        .package(path: "../NowPlaying"),
        .package(path: "../Shelf"),
        .package(path: "../Today"),
        .package(path: "../Tools"),
        .package(path: "../Transforms"),
    ],
    targets: [
        .target(name: "NotchKit", dependencies: [.product(name: "Core", package: "Core"), .product(name: "DesignSystem", package: "DesignSystem"), .product(name: "NowPlaying", package: "NowPlaying"), .product(name: "Shelf", package: "Shelf"), .product(name: "Today", package: "Today"), .product(name: "Tools", package: "Tools")]),
        .testTarget(name: "NotchKitTests", dependencies: ["NotchKit", .product(name: "DesignSystem", package: "DesignSystem"), .product(name: "Shelf", package: "Shelf"), .product(name: "Today", package: "Today"), .product(name: "Tools", package: "Tools"), .product(name: "Transforms", package: "Transforms")]),
    ]
)
