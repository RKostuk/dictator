// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Dictator",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "Dictator", targets: ["Dictator"]),
        .executable(name: "dictator-mcp", targets: ["DictatorMCP"]),
    ],
    dependencies: [
        // Core ML runtime for NVIDIA Parakeet models, including moondream/parakeet-ultra
        // (shipped as FluidInference/parakeet-ultra-coreml, loaded with `AsrModelVersion.ultra`).
        .package(url: "https://github.com/FluidInference/FluidAudio.git", exact: "0.18.4")
    ],
    targets: [
        .executableTarget(
            name: "Dictator",
            dependencies: [
                .product(name: "FluidAudio", package: "FluidAudio")
            ],
            path: "Sources/Dictator"
        ),
        // Read-only MCP server over the history, shipped inside the app bundle.
        .executableTarget(
            name: "DictatorMCP",
            path: "Sources/DictatorMCP"
        )
    ],
    swiftLanguageModes: [.v5]
)
