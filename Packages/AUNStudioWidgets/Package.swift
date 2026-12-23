// swift-tools-version: 6.0
import PackageDescription

/// Studio's widgets: what the app leaves for them, how it is read from the services, and the views. The widget extensions
/// (Apps/StudioWidgets) link this and nothing that signs in, so AUNCoreKit and AUNAccount stay out of it.
let package = Package(
    name: "AUNStudioWidgets",
    defaultLocalization: "en",
    platforms: [.iOS(.v17), .tvOS(.v17), .macOS(.v14)],
    products: [.library(name: "AUNStudioWidgets", targets: ["AUNStudioWidgets"])],
    dependencies: [.package(path: "../AUNCoreBridge"), .package(path: "../AUNDesign")],
    targets: [
        .target(name: "AUNStudioWidgets", dependencies: ["AUNCoreBridge", "AUNDesign"]),
        .testTarget(name: "AUNStudioWidgetsTests", dependencies: ["AUNStudioWidgets"]),
    ]
)
