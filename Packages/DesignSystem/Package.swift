// swift-tools-version: 6.4
import PackageDescription

let package = Package(
    name: "DesignSystem",
    platforms: [.macOS(.v27)],
    products: [.library(name: "DesignSystem", targets: ["DesignSystem"])],
    dependencies: [
    ],
    targets: [
        .target(name: "DesignSystem", dependencies: []),
        .testTarget(name: "DesignSystemTests", dependencies: ["DesignSystem"]),
    ]
)
