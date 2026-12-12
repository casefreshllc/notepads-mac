// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Notepads",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(
            name: "Notepads",
            path: "Sources/Notepads"
        ),
        .testTarget(
            name: "NotepadsTests",
            dependencies: ["Notepads"],
            path: "Tests/NotepadsTests"
        )
    ]
)
