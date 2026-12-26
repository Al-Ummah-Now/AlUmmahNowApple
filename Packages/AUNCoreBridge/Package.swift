// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "AUNCoreBridge",
    defaultLocalization: "en",
    platforms: [.iOS(.v17), .tvOS(.v17), .macOS(.v14)],
    products: [.library(name: "AUNCoreBridge", targets: ["AUNCoreBridge"])],
    dependencies: [.package(path: "../AUNBrand")],
    targets: [
        .target(
            name: "AUNCoreBridge", dependencies: ["AUNBrand"],
            resources: [
                .copy("Resources/fixture-video.mp4"), .copy("Resources/thumbs"), .copy("Resources/shorts"),
                .copy("Resources/videos"),
                .copy("Resources/channels"), .copy("Resources/fixture-review.mp4"),
                .copy("Resources/fixture-review-en.mp4"),
            ]),
        .testTarget(
            name: "AUNCoreBridgeTests", dependencies: ["AUNCoreBridge"],
            resources: [
                .copy("Resources/app-update-versions.json"), .copy("Resources/admin-summary.json"),
                .copy("Resources/admin-summary-moderator.json"), .copy("Resources/admin-qa-answers.json"),
                .copy("Resources/native-admin-routes.json"), .copy("Resources/review-flag-answers.json"),
            ]),
    ]
)
