// swift-tools-version: 6.2

import PackageDescription

let package = Package(
    name: "Distribution",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        // the distribution index, release manifests, `latest` lines and the Mach-O checks
        // a publisher (`sbm publish`) and an install client share
        .library(
            name: "Distribution",
            targets: ["Distribution"]
        ),
    ],
    dependencies: [
        .package(url: "https://github.com/swift-lco/Primitives.git", branch: "master"),
        .package(url: "https://github.com/swift-lco/Version.git", branch: "master"),
    ],
    targets: [
        .target(
            name: "Distribution",
            dependencies: [
                .product(name: "Primitives", package: "Primitives"),
                .product(name: "Version", package: "Version"),
            ]
        ),
    ]
)
