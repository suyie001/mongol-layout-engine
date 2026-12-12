// swift-tools-version: 5.9

import PackageDescription

let package = Package(
    name: "MongolLayoutEngine",
    platforms: [
        .iOS(.v15),
        .macOS(.v13),
    ],
    products: [
        .library(
            name: "MongolLayoutEngine",
            targets: ["MongolLayoutEngine"]
        ),
    ],
    targets: [
        .binaryTarget(
            name: "CMglFfi",
            path: "Artifacts/MglFfi.xcframework"
        ),
        .target(
            name: "MongolLayoutEngine",
            dependencies: ["CMglFfi"]
        ),
        .testTarget(
            name: "MongolLayoutEngineTests",
            dependencies: ["MongolLayoutEngine"]
        ),
    ]
)
