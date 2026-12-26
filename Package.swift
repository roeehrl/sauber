// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Sauber",
    defaultLocalization: "en",
    platforms: [.macOS("27.0")],
    products: [
        .library(name: "SauberCore", targets: ["SauberCore"]),
        .library(name: "SauberUI", targets: ["SauberUI"]),
        .executable(name: "SauberApp", targets: ["SauberApp"]),
        .executable(name: "sauber", targets: ["sauber"]),
        .executable(name: "SauberHelper", targets: ["SauberHelper"]),
    ],
    targets: [
        // The engine: scanning, safety checks, cleaning, rules, updates. No UI.
        .target(name: "SauberCore"),
        // Every screen, the design system and the models behind the screens.
        .target(
            name: "SauberUI",
            dependencies: ["SauberCore"],
            swiftSettings: [.defaultIsolation(MainActor.self)]
        ),
        // The app itself: scenes and start-up only.
        .executableTarget(
            name: "SauberApp",
            dependencies: ["SauberUI"],
            swiftSettings: [.defaultIsolation(MainActor.self)]
        ),
        // The `sauber` command.
        .executableTarget(name: "sauber", dependencies: ["SauberCore"]),
        // The root helper, started by launchd on request.
        .executableTarget(name: "SauberHelper", dependencies: ["SauberCore"]),
        .testTarget(name: "SauberCoreTests", dependencies: ["SauberCore"]),
        .testTarget(name: "SauberUITests", dependencies: ["SauberUI"]),
    ],
    swiftLanguageModes: [.v6]
)
