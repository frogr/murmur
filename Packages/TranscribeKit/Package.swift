// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "TranscribeKit",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [
        .library(name: "TranscribeKit", targets: ["TranscribeKit"])
    ],
    dependencies: [
        .package(path: "../MurmurCore"),
        .package(url: "https://github.com/argmaxinc/WhisperKit", from: "0.9.0")
    ],
    targets: [
        .target(
            name: "TranscribeKit",
            dependencies: [
                .product(name: "MurmurCore", package: "MurmurCore"),
                .product(name: "WhisperKit", package: "WhisperKit", condition: .when(platforms: [.macOS]))
            ]
        ),
        .testTarget(name: "TranscribeKitTests", dependencies: ["TranscribeKit"])
    ]
)
