// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MarginCore",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "MarginCore", targets: ["MarginCore"]),
        .library(name: "MarginFixtures", targets: ["MarginFixtures"]),
    ],
    targets: [
        .target(name: "MarginCore"),
        .target(name: "MarginFixtures"),
        .executableTarget(name: "margin-lab", dependencies: ["MarginCore", "MarginFixtures"]),
        .testTarget(
            name: "MarginCoreTests",
            dependencies: ["MarginCore", "MarginFixtures", "margin-lab"],
            resources: [.copy("Fixtures")]
        ),
    ]
)
