// swift-tools-version: 6.4
import PackageDescription

let package = Package(
    name: "NowPlaying",
    platforms: [.macOS(.v27)],
    products: [.library(name: "NowPlaying", targets: ["NowPlaying"])],
    dependencies: [
        .package(path: "../Core"),
    ],
    targets: [
        .target(name: "NowPlaying", dependencies: [.product(name: "Core", package: "Core")]),
        .testTarget(name: "NowPlayingTests", dependencies: ["NowPlaying"], resources: [.copy("Fixtures")]),
    ]
)
