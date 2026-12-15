// swift-tools-version: 6.2

import PackageDescription

let package = Package(
    name: "winch",
    platforms: [.macOS(.v26)],
    products: [.executable(name: "winch", targets: ["Winch"])],
    targets: [
        .target(name: "CWinch"),
        .executableTarget(name: "Winch", dependencies: ["CWinch"]),
        .testTarget(name: "WinchTests", dependencies: ["Winch"]),
    ]
)
