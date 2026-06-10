// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "MurmurCore",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [
        .library(name: "MurmurCore", targets: ["MurmurCore"])
    ],
    targets: [
        .target(name: "MurmurCore"),
        .testTarget(name: "MurmurCoreTests", dependencies: ["MurmurCore"])
    ]
)
