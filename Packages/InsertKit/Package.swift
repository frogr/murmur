// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "InsertKit",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "InsertKit", targets: ["InsertKit"])
    ],
    dependencies: [
        .package(path: "../MurmurCore")
    ],
    targets: [
        .target(
            name: "InsertKit",
            dependencies: [.product(name: "MurmurCore", package: "MurmurCore")]
        ),
        .testTarget(name: "InsertKitTests", dependencies: ["InsertKit"])
    ]
)
