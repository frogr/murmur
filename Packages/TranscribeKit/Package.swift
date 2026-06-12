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
        .package(url: "https://github.com/argmaxinc/WhisperKit", from: "0.9.0"),
        .package(url: "https://github.com/FluidInference/FluidAudio.git", from: "0.12.4")
    ],
    targets: [
        .target(
            name: "TranscribeKit",
            dependencies: [
                .product(name: "MurmurCore", package: "MurmurCore"),
                .product(name: "WhisperKit", package: "WhisperKit", condition: .when(platforms: [.macOS])),
                .product(name: "FluidAudio", package: "FluidAudio", condition: .when(platforms: [.macOS]))
            ]
        ),
        .testTarget(name: "TranscribeKitTests", dependencies: ["TranscribeKit"])
    ]
)
