// swift-tools-version: 5.10

import PackageDescription

let package = Package(
    name: "Spruce",
    platforms: [
        .macOS(.v13),
    ],
    products: [
        .executable(name: "Spruce", targets: ["Spruce"]),
    ],
    targets: [
        .executableTarget(
            name: "Spruce",
            path: "Sources/Spruce"
        ),
        .testTarget(
            name: "SpruceTests",
            dependencies: ["Spruce"],
            path: "Tests/SpruceTests"
        ),
    ]
)

