// swift-tools-version: 5.9
import PackageDescription

// 两个 App 共用的 SwiftUI 视图。只负责展示，规则与计算都在 FundCore。
let package = Package(
    name: "FundUI",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [
        .library(name: "FundUI", targets: ["FundUI"]),
    ],
    dependencies: [
        .package(path: "../FundCore"),
    ],
    targets: [
        .target(name: "FundUI", dependencies: ["FundCore"]),
    ]
)
