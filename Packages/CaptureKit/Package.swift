// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "CaptureKit",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [
        .library(name: "CaptureKit", targets: ["CaptureKit"])
    ],
    dependencies: [
        .package(path: "../MurmurCore")
    ],
    targets: [
        .target(
            name: "CaptureKit",
            dependencies: [.product(name: "MurmurCore", package: "MurmurCore")]
        ),
        .testTarget(name: "CaptureKitTests", dependencies: ["CaptureKit"])
    ]
)
