// swift-tools-version: 6.4
import PackageDescription

let package = Package(
    name: "Today",
    platforms: [.macOS(.v27)],
    products: [.library(name: "Today", targets: ["Today"])],
    dependencies: [
        .package(path: "../Core"),
        .package(path: "../DesignSystem"),
    ],
    targets: [
        .target(name: "Today", dependencies: [.product(name: "Core", package: "Core"), .product(name: "DesignSystem", package: "DesignSystem")]),
        .testTarget(name: "TodayTests", dependencies: ["Today"]),
    ]
)
