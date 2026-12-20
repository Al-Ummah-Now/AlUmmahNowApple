// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "AUNViewerClip",
    defaultLocalization: "en",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [.library(name: "AUNViewerClip", targets: ["AUNViewerClip"])],
    dependencies: [.package(path: "../AUNBrand")],
    targets: [
        .target(name: "AUNViewerClip", dependencies: ["AUNBrand"]),
        .testTarget(name: "AUNViewerClipTests", dependencies: ["AUNViewerClip"]),
    ]
)
