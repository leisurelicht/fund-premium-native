// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "FundCore",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [
        .library(name: "FundCore", targets: ["FundCore"]),
    ],
    targets: [
        .target(
            name: "FundCore",
            swiftSettings: [.enableExperimentalFeature("StrictConcurrency")]
        ),
        .testTarget(name: "FundCoreTests", dependencies: ["FundCore"]),
    ]
)
