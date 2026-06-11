// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "MurmurMac",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(path: "../../Packages/MurmurCore"),
        .package(path: "../../Packages/CaptureKit"),
        .package(path: "../../Packages/TranscribeKit"),
        .package(path: "../../Packages/InsertKit"),
        .package(path: "../../Packages/RefineKit"),
        .package(path: "../../Packages/LlamaEngine"),
        .package(path: "../../Packages/ClipKit"),
        // Vendored (v2.4.0, MIT) with #Preview compiled out — the SwiftUI
        // previews macro plugin only ships with full Xcode. See DECISIONS.md.
        .package(path: "../../Packages/Vendor/KeyboardShortcuts")
    ],
    targets: [
        .executableTarget(
            name: "MurmurMac",
            dependencies: [
                .product(name: "MurmurCore", package: "MurmurCore"),
                .product(name: "CaptureKit", package: "CaptureKit"),
                .product(name: "TranscribeKit", package: "TranscribeKit"),
                .product(name: "InsertKit", package: "InsertKit"),
                .product(name: "RefineKit", package: "RefineKit"),
                .product(name: "LlamaEngine", package: "LlamaEngine"),
                .product(name: "ClipKit", package: "ClipKit"),
                .product(name: "KeyboardShortcuts", package: "KeyboardShortcuts")
            ]
        ),
        // Headless GATE-1-machinery check (say -> WhisperKit -> refiners);
        // not shipped. swift run murmur-smoke
        .executableTarget(
            name: "murmur-smoke",
            dependencies: [
                .product(name: "MurmurCore", package: "MurmurCore"),
                .product(name: "RefineKit", package: "RefineKit"),
                .product(name: "TranscribeKit", package: "TranscribeKit")
            ]
        ),
        // Accuracy + bleed-rejection benchmark over a battery of synthesized
        // recordings (real Whisper + real echo cancellation). Reports WER and
        // bleed rejection. Not shipped. swift run -c release murmur-bench
        .executableTarget(
            name: "murmur-bench",
            dependencies: [
                .product(name: "MurmurCore", package: "MurmurCore"),
                .product(name: "CaptureKit", package: "CaptureKit"),
                .product(name: "RefineKit", package: "RefineKit"),
                .product(name: "TranscribeKit", package: "TranscribeKit")
            ]
        )
    ]
)
