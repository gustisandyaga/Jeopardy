// swift-tools-version: 6.2
//
//  Integration harness for the Host multiplayer stack: the REAL
//  LocalBonjourHostTransport + MultiplayerHostCoordinator + GameSession, driven
//  over real localhost WebSocket connections. The app has no test target, so the
//  app's source files are symlinked in (see Sources/Harness/*.swift that are links)
//  and compiled with the app's own settings (default actor isolation = MainActor).
//  Run with ./run.sh. Not part of the Xcode project.
//
import PackageDescription

let package = Package(
    name: "MultiplayerIntegration",
    platforms: [.macOS(.v14)],
    dependencies: [.package(path: "../../Packages/JeopardyKit")],
    targets: [
        .executableTarget(
            name: "Harness",
            dependencies: [.product(name: "JeopardyKit", package: "JeopardyKit")],
            swiftSettings: [.swiftLanguageMode(.v5), .defaultIsolation(MainActor.self)]
        ),
    ]
)
