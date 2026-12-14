// swift-tools-version: 6.2

import PackageDescription

let package = Package(
    name: "winch",
    platforms: [.macOS(.v26)],
    products: [.executable(name: "winch", targets: ["Winch"])],
    targets: [
        .executableTarget(name: "Winch"),
        .testTarget(name: "WinchTests", dependencies: ["Winch"]),
    ]
)
