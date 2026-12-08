// swift-tools-version:6.0
//
// OatCore: everything in Oat that doesn't need AppKit, SwiftUI or audio
// hardware. The macOS app, the `oat-mcp` server, the `oatctl` tool and the
// cloud service all build on it, and it builds and tests on Linux too.

import PackageDescription

let package = Package(
    name: "OatCore",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "OatCore", targets: ["OatCore"]),
        .library(name: "OatMCP", targets: ["OatMCP"]),
        .executable(name: "oat-mcp", targets: ["oat-mcp"]),
        .executable(name: "oatctl", targets: ["oatctl"])
    ],
    dependencies: [
        .package(url: "https://github.com/groue/GRDB.swift", from: "7.0.0"),
        .package(url: "https://github.com/modelcontextprotocol/swift-sdk", from: "0.12.0")
    ],
    targets: [
        .target(
            name: "OatCore",
            dependencies: [.product(name: "GRDB", package: "GRDB.swift")]
        ),
        .target(
            name: "OatMCP",
            dependencies: [
                "OatCore",
                .product(name: "MCP", package: "swift-sdk"),
                .product(name: "GRDB", package: "GRDB.swift")
            ]
        ),
        .executableTarget(name: "oat-mcp", dependencies: ["OatMCP"]),
        .executableTarget(name: "oatctl", dependencies: ["OatCore"]),
        .testTarget(
            name: "OatCoreTests",
            dependencies: ["OatCore", "OatMCP", .product(name: "MCP", package: "swift-sdk")]
        )
    ],
    swiftLanguageModes: [.v5]
)
