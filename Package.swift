// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "superscraper",
    platforms: [.macOS(.v13), .iOS(.v16)],
    products: [
        .library(name: "SuperscraperEngine", targets: ["SuperscraperEngine"]),
        .executable(name: "superscraper", targets: ["superscraper-cli"]),
        .executable(name: "SuperscraperTestbed", targets: ["SuperscraperTestbed"]),
    ],
    dependencies: [
        .package(url: "https://github.com/weichsel/ZIPFoundation.git", from: "0.9.19"),
        .package(url: "https://github.com/apple/swift-argument-parser.git", from: "1.3.0"),
    ],
    targets: [
        .target(
            name: "SuperscraperEngine",
            dependencies: [.product(name: "ZIPFoundation", package: "ZIPFoundation")],
            resources: [.copy("Resources/runtime.js")]
        ),
        .executableTarget(
            name: "superscraper-cli",
            dependencies: [
                "SuperscraperEngine",
                .product(name: "ArgumentParser", package: "swift-argument-parser"),
            ]
        ),
        .executableTarget(
            name: "SuperscraperTestbed",
            dependencies: ["SuperscraperEngine"]
        ),
        .testTarget(name: "SuperscraperEngineTests", dependencies: ["SuperscraperEngine"]),
    ]
)
