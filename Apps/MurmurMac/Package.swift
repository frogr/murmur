// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "MurmurMac",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(path: "../../Packages/MurmurCore")
    ],
    targets: [
        .executableTarget(
            name: "MurmurMac",
            dependencies: [
                .product(name: "MurmurCore", package: "MurmurCore")
            ]
        )
    ]
)
