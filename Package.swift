// swift-tools-version: 6.2

import PackageDescription

let package = Package(
    name: "winch",
    platforms: [.macOS(.v26)],
    products: [
        .executable(name: "winch", targets: ["WinchCLI"]),
        .executable(name: "winch-switch", targets: ["WinchSwitch"]),
        .executable(name: "winch-hotkey", targets: ["WinchHotkey"]),
    ],
    targets: [
        .plugin(name: "VersionPlugin", capability: .buildTool()),
        .target(name: "WinchVersion", plugins: ["VersionPlugin"]),
        .target(name: "CWinch"),
        .target(name: "Winch", dependencies: ["CWinch"]),
        .target(name: "WinchSwitcher", dependencies: ["Winch", "WinchVersion"]),
        .executableTarget(name: "WinchCLI", dependencies: ["Winch", "WinchVersion"]),
        .executableTarget(name: "WinchSwitch", dependencies: ["WinchSwitcher"]),
        .executableTarget(name: "WinchHotkey", dependencies: ["WinchVersion"]),
        .executableTarget(name: "WinchLauncher"),
        .testTarget(name: "WinchTests", dependencies: ["Winch", "WinchCLI", "WinchSwitcher", "WinchHotkey"]),
    ]
)
