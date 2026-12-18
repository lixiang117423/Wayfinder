// swift-tools-version: 5.9
// Wayfinder 原生 macOS 文件管理器包配置

import PackageDescription

let package = Package(
    name: "Wayfinder",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "WayfinderCore",
            targets: ["WayfinderCore"]
        ),
        .executable(
            name: "Wayfinder",
            targets: ["Wayfinder"]
        )
    ],
    targets: [
        .target(
            name: "WayfinderCore",
            path: "Sources/WayfinderCore"
        ),
        .executableTarget(
            name: "Wayfinder",
            dependencies: ["WayfinderCore"],
            path: "Sources/Wayfinder"
        ),
        .testTarget(
            name: "WayfinderCoreTests",
            dependencies: ["WayfinderCore"],
            path: "Tests/WayfinderCoreTests"
        )
    ]
)
