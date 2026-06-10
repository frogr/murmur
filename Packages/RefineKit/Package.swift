// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "RefineKit",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [
        .library(name: "RefineKit", targets: ["RefineKit"])
    ],
    dependencies: [
        .package(path: "../MurmurCore")
    ],
    targets: [
        .target(
            name: "RefineKit",
            dependencies: [.product(name: "MurmurCore", package: "MurmurCore")]
        ),
        .testTarget(name: "RefineKitTests", dependencies: ["RefineKit"])
    ]
)
