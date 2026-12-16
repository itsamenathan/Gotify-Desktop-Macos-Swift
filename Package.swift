// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "GotifyDesktop",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "GotifyCore", targets: ["GotifyCore"]),
        .executable(name: "GotifyDesktop", targets: ["GotifyDesktop"]),
    ],
    targets: [
        .target(name: "GotifyCore"),
        .executableTarget(name: "GotifyDesktop", dependencies: ["GotifyCore"]),
        .testTarget(name: "GotifyCoreTests", dependencies: ["GotifyCore"]),
    ]
)
