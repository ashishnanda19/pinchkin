// swift-tools-version: 6.4
import PackageDescription

let package = Package(
    name: "Transforms",
    platforms: [.macOS(.v27)],
    products: [.library(name: "Transforms", targets: ["Transforms"])],
    dependencies: [
        .package(path: "../Core"),
        .package(path: "../DesignSystem"),
    ],
    targets: [
        .target(name: "Transforms", dependencies: [.product(name: "Core", package: "Core"), .product(name: "DesignSystem", package: "DesignSystem")]),
        .testTarget(name: "TransformsTests", dependencies: ["Transforms"]),
    ]
)
