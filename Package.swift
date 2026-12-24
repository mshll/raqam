// swift-tools-version:6.0

import PackageDescription

let package = Package(
    name: "raqam",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [
        .library(name: "Raqam", targets: ["Raqam"]),
    ],
    targets: [
        .target(
            name: "Raqam",
            resources: [.copy("Resources")]
        ),
        .testTarget(
            name: "RaqamTests",
            dependencies: ["Raqam"]
        ),
    ]
)
