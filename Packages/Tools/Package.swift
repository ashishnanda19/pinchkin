// swift-tools-version: 6.4
import PackageDescription

let package = Package(
    name: "Tools",
    platforms: [.macOS(.v27)],
    products: [.library(name: "Tools", targets: ["Tools"])],
    dependencies: [
        .package(path: "../Core"),
        .package(path: "../DesignSystem"),
        .package(path: "../Today"),
        .package(path: "../Transforms"),
    ],
    targets: [
        .target(name: "Tools", dependencies: [.product(name: "Core", package: "Core"), .product(name: "DesignSystem", package: "DesignSystem"), .product(name: "Today", package: "Today"), .product(name: "Transforms", package: "Transforms")]),
        .testTarget(name: "ToolsTests", dependencies: ["Tools", .product(name: "Transforms", package: "Transforms"), .product(name: "Today", package: "Today"), .product(name: "DesignSystem", package: "DesignSystem")]),
    ]
)
