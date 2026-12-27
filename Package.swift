// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "tswift",
    platforms: [.macOS(.v26)],
    products: [
        .library(name: "TSwift", targets: ["TSwift"]),
        .executable(name: "tswift", targets: ["tswift-cli"]),
    ],
    targets: [
        // One module on purpose: the optimizer sees every hot path at once.
        .target(name: "TSwift"),
        .executableTarget(name: "tswift-cli", dependencies: ["TSwift"]),
        // Writes the AST, kind and diagnostic tables from Microsoft's schema.
        .executableTarget(name: "tswift-gen"),
        .testTarget(name: "TSwiftTests", dependencies: ["TSwift"]),
    ]
)
