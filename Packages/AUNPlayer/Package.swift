// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "AUNPlayer",
    defaultLocalization: "en",
    platforms: [.iOS(.v17), .tvOS(.v17), .macOS(.v14)],
    products: [.library(name: "AUNPlayer", targets: ["AUNPlayer"])],
    dependencies: [.package(path: "../AUNCoreBridge"), .package(path: "../AUNDesign")],
    targets: [
        .target(
            name: "AUNPlayer", dependencies: ["AUNCoreBridge", "AUNDesign"],
            // One by one, so the font keeps its name at the top of the bundle
            resources: [
                .copy("Resources/TashkeelCaptions.woff2"), .copy("Resources/OFL-TashkeelCaptions.txt"),
            ]),
        .testTarget(
            name: "AUNPlayerTests", dependencies: ["AUNPlayer"],
            resources: [.copy("Resources/caption-vowel-marks.vectors.json")]),
    ]
)
