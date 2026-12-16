// swift-tools-version: 6.2

import PackageDescription

let package = Package(
    name: "winch",
    platforms: [.macOS(.v26)],
    products: [
        .executable(name: "winch", targets: ["WinchCLI"]),
        .executable(name: "winch-switch", targets: ["WinchSwitch"]),
    ],
    targets: [
        .target(name: "CWinch"),
        .target(name: "Winch", dependencies: ["CWinch"]),
        .target(name: "WinchSwitcher", dependencies: ["Winch"]),
        .executableTarget(name: "WinchCLI", dependencies: ["Winch"]),
        .executableTarget(name: "WinchSwitch", dependencies: ["WinchSwitcher"]),
        .testTarget(name: "WinchTests", dependencies: ["Winch", "WinchCLI", "WinchSwitcher"]),
    ]
)
