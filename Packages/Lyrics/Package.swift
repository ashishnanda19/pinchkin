// swift-tools-version: 6.4
import PackageDescription

let package = Package(
    name: "Lyrics",
    platforms: [.macOS(.v27)],
    products: [.library(name: "Lyrics", targets: ["Lyrics"])],
    dependencies: [.package(path: "../Core")],
    targets: [
        .target(name: "Lyrics", dependencies: [.product(name: "Core", package: "Core")]),
        .testTarget(name: "LyricsTests", dependencies: ["Lyrics"]),
    ]
)
