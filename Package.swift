// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Setform",
    platforms: [.iOS(.v18), .macOS(.v14)],
    products: [.library(name: "LiftingCore", targets: ["LiftingCore"]), .executable(name: "Setform", targets: ["LiftingApp"])],
    targets: [
        .target(name: "LiftingCore"),
        .executableTarget(name: "LiftingApp", dependencies: ["LiftingCore"]),
        .testTarget(name: "LiftingCoreTests", dependencies: ["LiftingCore"]),
        .testTarget(name: "LiftingAppTests", dependencies: ["LiftingApp", "LiftingCore"])
    ],
    swiftLanguageModes: [.v5]
)
