// swift-tools-version: 6.2
import PackageDescription

// The system the programs are built for and the system they still run on are two numbers.
// SwiftPM's linker step writes the second into both, and macOS decides by the first whether a
// program gets the present look and behaviour or those of the older system. So the linker is
// told both: runs on 15.0, built for 27.0. Raise `builtFor` with the SDK the app is tested on.
let runsOn = "15.0", builtFor = "27.0"
let builtForCurrentSystem: [LinkerSetting] = [
    .unsafeFlags(["-platform_version", "macos", runsOn, builtFor].flatMap { ["-Xlinker", $0] }),
]

let package = Package(
    name: "Sauber",
    defaultLocalization: "en",
    platforms: [.macOS(runsOn)],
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
            swiftSettings: [.defaultIsolation(MainActor.self)],
            linkerSettings: builtForCurrentSystem
        ),
        // The `sauber` command.
        .executableTarget(name: "sauber", dependencies: ["SauberCore"], linkerSettings: builtForCurrentSystem),
        // The root helper, started by launchd on request.
        .executableTarget(name: "SauberHelper", dependencies: ["SauberCore"], linkerSettings: builtForCurrentSystem),
        .testTarget(name: "SauberCoreTests", dependencies: ["SauberCore"]),
        .testTarget(name: "SauberUITests", dependencies: ["SauberUI"]),
    ],
    swiftLanguageModes: [.v6]
)
