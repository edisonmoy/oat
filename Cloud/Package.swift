// swift-tools-version:6.0
//
// Oat Cloud: an optional, self-hosted service for the Oat app.
//
// * Sync: the app uploads finished meetings (notes, transcript, insights;
//   never audio) with `PUT /v1/meetings/{uid}`.
// * Share links: `POST /v1/meetings/{uid}/share` returns a public, read-only
//   page with the meeting's notes.
// * Remote MCP: `POST /mcp` serves the same tools as `oat-mcp` over
//   Streamable HTTP, so agents that can't run a local process (Claude on the
//   web, hosted agents) can read your meetings.
//
// Every endpoint except the share pages needs `Authorization: Bearer <token>`.

import PackageDescription

let package = Package(
    name: "OatCloud",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "oat-cloud", targets: ["oat-cloud"])
    ],
    dependencies: [
        .package(path: "../Packages/OatCore"),
        .package(url: "https://github.com/hummingbird-project/hummingbird", from: "2.9.0"),
        .package(url: "https://github.com/modelcontextprotocol/swift-sdk", from: "0.12.0"),
        .package(url: "https://github.com/groue/GRDB.swift", from: "7.0.0"),
        .package(url: "https://github.com/apple/swift-http-types", from: "1.0.0")
    ],
    targets: [
        .target(
            name: "OatCloud",
            dependencies: [
                .product(name: "OatCore", package: "OatCore"),
                .product(name: "OatMCP", package: "OatCore"),
                .product(name: "Hummingbird", package: "hummingbird"),
                .product(name: "MCP", package: "swift-sdk"),
                .product(name: "GRDB", package: "GRDB.swift"),
                .product(name: "HTTPTypes", package: "swift-http-types")
            ]
        ),
        .executableTarget(name: "oat-cloud", dependencies: ["OatCloud"]),
        .testTarget(
            name: "OatCloudTests",
            dependencies: [
                "OatCloud",
                .product(name: "OatCore", package: "OatCore"),
                .product(name: "HummingbirdTesting", package: "hummingbird")
            ]
        )
    ],
    swiftLanguageModes: [.v5]
)
