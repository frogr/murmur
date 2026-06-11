// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "LlamaEngine",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "LlamaEngine", targets: ["LlamaEngine"])
    ],
    dependencies: [
        .package(path: "../MurmurCore"),
        .package(path: "../RefineKit")
    ],
    targets: [
        .target(
            name: "LlamaEngine",
            dependencies: [
                .product(name: "MurmurCore", package: "MurmurCore"),
                .product(name: "RefineKit", package: "RefineKit"),
                "llama"
            ]
        ),
        // Headless smoke test (swift run llama-smoke); not shipped.
        .executableTarget(
            name: "llama-smoke",
            dependencies: ["LlamaEngine"]
        ),
        .testTarget(
            name: "LlamaEngineTests",
            dependencies: ["LlamaEngine"]
        ),
        // Populated by scripts/fetch-llama.sh (pinned llama.cpp release).
        .binaryTarget(name: "llama", path: "llama.xcframework")
    ]
)
