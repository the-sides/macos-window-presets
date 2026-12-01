// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "WindowPresets",
    platforms: [.macOS(.v13)],
    products: [.executable(name: "window-presets", targets: ["WindowPresets"])],
    targets: [
        .executableTarget(name: "WindowPresets"),
    ]
)
