// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "AUNStudio",
    defaultLocalization: "en",
    platforms: [.iOS(.v17), .tvOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "AUNStudio", targets: ["AUNStudio"]),
        // The camera and microphone. Apart from AUNStudio, which the Admin apps link too: an app that links this needs
        // camera and microphone purpose strings (and, on the Mac, the sandbox entitlements), or its upload is refused.
        .library(name: "AUNStudioCapture", targets: ["AUNStudioCapture"]),
    ],
    dependencies: [
        .package(path: "../AUNCoreBridge"), .package(path: "../AUNDesign"), .package(path: "../AUNAccount"),
        .package(path: "../AUNPlayer"), .package(path: "../AUNStudioWidgets"), .package(path: "../AUNWidgetParts"),
    ],
    targets: [
        .target(
            name: "AUNStudio",
            dependencies: ["AUNCoreBridge", "AUNDesign", "AUNAccount", "AUNPlayer", "AUNStudioWidgets", "AUNWidgetParts"]),
        .target(name: "AUNStudioCapture", dependencies: ["AUNStudio", "AUNCoreBridge"]),
        .testTarget(name: "AUNStudioTests", dependencies: ["AUNStudio", "AUNStudioCapture"]),
    ]
)
