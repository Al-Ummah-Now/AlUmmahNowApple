// swift-tools-version: 6.0
import PackageDescription

/// The Admin app's widgets: which there are, what each says and how it looks. The extensions link this and nothing that signs
/// in, so AUNCoreKit and AUNAdmin stay out of it.
let package = Package(
    name: "AUNAdminWidgets",
    defaultLocalization: "en",
    platforms: [.iOS(.v17), .tvOS(.v17), .macOS(.v14)],
    products: [.library(name: "AUNAdminWidgets", targets: ["AUNAdminWidgets"])],
    dependencies: [
        .package(path: "../AUNCoreBridge"), .package(path: "../AUNDesign"), .package(path: "../AUNWidgetParts"),
    ],
    targets: [
        .target(name: "AUNAdminWidgets", dependencies: ["AUNCoreBridge", "AUNDesign", "AUNWidgetParts"]),
        .testTarget(
            name: "AUNAdminWidgetsTests",
            dependencies: ["AUNAdminWidgets", .product(name: "AUNWidgetFrames", package: "AUNWidgetParts")]),
    ]
)
