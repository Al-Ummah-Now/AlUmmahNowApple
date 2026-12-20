// swift-tools-version: 6.0
import PackageDescription

// The brand an app was built for (docs/BRANDS.md). No dependencies, so the App Clip can use it too.
let package = Package(
    name: "AUNBrand",
    platforms: [.iOS(.v17), .tvOS(.v17), .macOS(.v14)],
    products: [.library(name: "AUNBrand", targets: ["AUNBrand"])],
    targets: [
        .target(name: "AUNBrand"),
        .testTarget(name: "AUNBrandTests", dependencies: ["AUNBrand"]),
    ]
)
