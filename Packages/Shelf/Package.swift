// swift-tools-version: 6.4
import PackageDescription

let package = Package(
    name: "Shelf",
    platforms: [.macOS(.v27)],
    products: [.library(name: "Shelf", targets: ["Shelf"])],
    dependencies: [
        .package(path: "../Core"),
        .package(path: "../DesignSystem"),
        .package(path: "../Transforms"),
    ],
    targets: [
        .target(name: "Shelf", dependencies: [.product(name: "Core", package: "Core"), .product(name: "DesignSystem", package: "DesignSystem"), .product(name: "Transforms", package: "Transforms")]),
        .testTarget(name: "ShelfTests", dependencies: ["Shelf", .product(name: "DesignSystem", package: "DesignSystem")]),
    ]
)
