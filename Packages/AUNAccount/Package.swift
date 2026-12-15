// swift-tools-version: 6.0
import PackageDescription

// Sign-in and account control shared by every app that signs in: the web authenticator, the account avatar, the
// delete-account dialog, and the viewer's session. Studio and Admin reach it through AUNStudio, the viewer apps
// through AUNFeatures.
let package = Package(
    name: "AUNAccount",
    defaultLocalization: "en",
    platforms: [.iOS(.v17), .tvOS(.v17), .macOS(.v14)],
    products: [.library(name: "AUNAccount", targets: ["AUNAccount"])],
    dependencies: [.package(path: "../AUNCoreBridge"), .package(path: "../AUNDesign")],
    targets: [
        .target(name: "AUNAccount", dependencies: ["AUNCoreBridge", "AUNDesign"]),
        .testTarget(name: "AUNAccountTests", dependencies: ["AUNAccount"]),
    ]
)
