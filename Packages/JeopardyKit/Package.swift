// swift-tools-version: 6.0
//
//  Package.swift
//  JeopardyKit
//
//  The shared contract between the macOS Host app and the (future) player
//  clients: game-state value types, the wire protocol, and transport
//  protocols. Pure Swift, Foundation only, no third-party dependencies, so it
//  builds for macOS and iOS and can be tested with `swift test`.
//

import PackageDescription

let package = Package(
    name: "JeopardyKit",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [
        .library(name: "JeopardyKit", targets: ["JeopardyKit"]),
    ],
    targets: [
        .target(
            name: "JeopardyKit",
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .testTarget(
            name: "JeopardyKitTests",
            dependencies: ["JeopardyKit"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
    ]
)
