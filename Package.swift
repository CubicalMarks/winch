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
        .target(name: "WinchOutput"),
        .target(name: "CWinch"),
        .target(name: "WinchAliases"),
        .target(name: "Winch", dependencies: ["CWinch", "WinchAliases"]),
        .target(name: "WinchSwitcher", dependencies: ["Winch", "WinchOutput", "WinchVersion"]),
        .executableTarget(name: "WinchCLI", dependencies: ["Winch", "WinchAliases", "WinchOutput", "WinchVersion"]),
        .executableTarget(name: "WinchSwitch", dependencies: ["WinchSwitcher"]),
        .executableTarget(
            name: "WinchHotkey", dependencies: ["Winch", "CWinch", "WinchAliases", "WinchOutput", "WinchVersion"],
            resources: [.embedInCode("mark.png")]),
        .executableTarget(name: "WinchLauncher", dependencies: ["WinchVersion"]),
        .testTarget(name: "WinchTests", dependencies: ["Winch", "WinchCLI", "WinchSwitcher", "WinchHotkey", "WinchOutput"]),
    ]
)
