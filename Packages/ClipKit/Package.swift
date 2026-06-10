// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "ClipKit",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "ClipKit", targets: ["ClipKit"])
    ],
    dependencies: [
        .package(path: "../MurmurCore"),
        .package(url: "https://github.com/groue/GRDB.swift.git", from: "7.0.0")
    ],
    targets: [
        .target(
            name: "ClipKit",
            dependencies: [
                .product(name: "MurmurCore", package: "MurmurCore"),
                .product(name: "GRDB", package: "GRDB.swift")
            ]
        ),
        .testTarget(name: "ClipKitTests", dependencies: ["ClipKit"])
    ]
)
