// swift-tools-version: 6.2

import PackageDescription

let package = Package(
    name: "DistributionTests",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .executable(name: "t_distribution", targets: ["DistributionTests"]),
    ],
    dependencies: [
        .package(url: "https://github.com/swift-tooling/TestFlows.git", branch: "master"),
        .package(url: "https://github.com/swift-lco/Readers.git", branch: "master"),
        .package(path: ".."),
    ],
    targets: [
        .executableTarget(
            name: "DistributionTests",
            dependencies: [
                .product(name: "Distribution", package: "Distribution"),
                .product(name: "TestFlows", package: "TestFlows"),
                .product(name: "Readers", package: "Readers"),
            ]
        ),
    ]
)
