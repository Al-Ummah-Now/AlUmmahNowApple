// swift-tools-version: 6.0
import PackageDescription

/// What every app's widgets are drawn with: the ground with its star pattern, text sizes, charts and the small pieces
/// between them. It knows no app's numbers, so Studio's and Admin's widgets (and Admin's own charts) link it alike.
let package = Package(
    name: "AUNWidgetParts",
    defaultLocalization: "en",
    platforms: [.iOS(.v17), .tvOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "AUNWidgetParts", targets: ["AUNWidgetParts"]),
        // Made-up screens around the widgets for the review pictures. Only the test bundles link it.
        .library(name: "AUNWidgetFrames", targets: ["AUNWidgetFrames"]),
    ],
    dependencies: [.package(path: "../AUNCoreBridge"), .package(path: "../AUNDesign")],
    targets: [
        .target(name: "AUNWidgetParts", dependencies: ["AUNCoreBridge", "AUNDesign"]),
        .target(name: "AUNWidgetFrames", dependencies: ["AUNWidgetParts"]),
    ]
)
