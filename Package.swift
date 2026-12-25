// swift-tools-version: 6.0
import PackageDescription

// Builds the app with the Command Line Tools alone. Margin.xcodeproj compiles the same folders.
let package = Package(
    name: "Margin",
    platforms: [.macOS(.v14)],
    dependencies: [.package(path: "MarginCore")],
    targets: [
        .executableTarget(
            name: "Margin",
            dependencies: ["MarginCore", .product(name: "MarginFixtures", package: "MarginCore")],
            path: "Margin",
            exclude: ["Resources"]
        ),
        .testTarget(name: "MarginTests", dependencies: ["Margin", "MarginCore"], path: "MarginTests"),
    ]
)
